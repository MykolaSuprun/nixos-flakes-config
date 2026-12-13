/* Firefox Flow — Sidebery actor, parent side.
 *
 * Sidebery's sidebar is an extension page in its own process, out of reach of
 * the chrome stylesheet. The child actor asks for the Flow state when the
 * page loads; the engine pushes updates (layout, density, material, motion,
 * the Rail width state and the CSS) whenever they change. */

export class FlowSideberyParent extends JSWindowActorParent {
  static actors = new Set();

  static broadcast(win = null) {
    for (const actor of FlowSideberyParent.actors) {
      try {
        if (!win || actor.topWindow === win) {
          actor.sendAsyncMessage("FlowSidebery:update", actor.payload());
        }
      } catch (e) {
        FlowSideberyParent.actors.delete(actor);
      }
    }
  }

  /* Ask every live Sidebery page how it is styled. */
  static async probe() {
    const out = [];
    for (const actor of FlowSideberyParent.actors) {
      try {
        out.push(await actor.sendQuery("FlowSidebery:probe"));
      } catch (e) {
        FlowSideberyParent.actors.delete(actor);
      }
    }
    return out;
  }

  get topWindow() {
    return this.browsingContext?.topChromeWindow || null;
  }

  payload() {
    const { FlowEngine } = ChromeUtils.importESModule(
      "chrome://flow/content/FlowEngine.sys.mjs"
    );
    return FlowEngine.sideberyPayload(this.topWindow);
  }

  receiveMessage(msg) {
    if (msg.name === "FlowSidebery:hello") {
      FlowSideberyParent.actors.add(this);
      return this.payload();
    }
    return null;
  }

  didDestroy() {
    FlowSideberyParent.actors.delete(this);
  }
}
