/* Firefox Flow — Sidebery actor, child side (extension process).
 *
 * Runs for extension pages only and acts on Sidebery's sidebar page alone.
 * It mirrors Flow's state as attributes on the page's <html> and loads the
 * Flow CSS as an extra author sheet. The sheet sits beside Sidebery's own
 * Styles editor CSS, which keeps working and can still override it. */

const SIDEBERY_ID = "{3c078156-979c-498b-8990-85f7987dd929}";

export class FlowSideberyChild extends JSWindowActorChild {
  handleEvent(event) {
    if (event.type !== "DOMContentLoaded" || this.active) {
      return;
    }
    const doc = this.document;
    if (doc?.nodePrincipal?.addonId !== SIDEBERY_ID) {
      return;
    }
    if (!doc.location.pathname.endsWith("/sidebar/sidebar.html")) {
      return;
    }
    this.active = true;
    this.sendQuery("FlowSidebery:hello")
      .then(payload => this.apply(payload))
      .catch(() => {});
  }

  receiveMessage(msg) {
    if (!this.active) {
      return null;
    }
    if (msg.name === "FlowSidebery:update") {
      this.apply(msg.data);
    } else if (msg.name === "FlowSidebery:probe") {
      return this.probe();
    }
    return null;
  }

  /* For FlowEngine.status() and the Studio: is the styling in place? */
  probe() {
    const doc = this.document;
    const root = doc.getElementById("root");
    const cs = root ? this.contentWindow.getComputedStyle(root) : null;
    const active = doc.querySelector(".Tab[data-active='true'] .body");
    return {
      attrs: Object.fromEntries(
        [...doc.documentElement.attributes]
          .filter(a => a.name.startsWith("flow"))
          .map(a => [a.name, a.value])
      ),
      sheet: !!this.sheet,
      cssBytes: (this.css || "").length,
      width: this.contentWindow.innerWidth,
      background: cs?.backgroundColor ?? null,
      activeTab: active ? this.contentWindow.getComputedStyle(active).backgroundColor : null,
      sideberyTheme: root?.dataset.theme ?? null,
      sideberyDensity: root?.dataset.density ?? null,
    };
  }

  apply(payload) {
    const win = this.contentWindow;
    if (!payload || !win) {
      return;
    }
    const root = this.document.documentElement;
    for (const [name, value] of Object.entries(payload.attrs || {})) {
      if (payload.enabled && value !== false && value != null) {
        root.setAttribute(name, value === true ? "" : value);
      } else {
        root.removeAttribute(name);
      }
    }
    for (const [name, value] of Object.entries(payload.vars || {})) {
      if (payload.enabled) {
        root.style.setProperty(name, value);
      } else {
        root.style.removeProperty(name);
      }
    }
    root.toggleAttribute("flow", !!payload.enabled);

    const css = payload.enabled ? payload.css || "" : "";
    if (css === this.css) {
      return;
    }
    const utils = win.windowUtils;
    if (this.sheet) {
      try {
        utils.removeSheetUsingURIString(this.sheet, utils.AUTHOR_SHEET);
      } catch (e) {}
      this.sheet = null;
    }
    this.css = css;
    if (css) {
      this.sheet = "data:text/css;charset=utf-8," + encodeURIComponent(css);
      utils.loadSheetUsingURIString(this.sheet, utils.AUTHOR_SHEET);
    }
  }
}
