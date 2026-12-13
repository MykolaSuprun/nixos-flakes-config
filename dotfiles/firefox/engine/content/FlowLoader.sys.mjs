/* Firefox Flow — loader.
 *
 * Imported by the Nix-generated autoconfig fragment (mozilla.cfg) of the
 * Firefox wrapper. It runs before any browser window exists, so it only
 * registers observers: styles go in before a window is first shown, and the
 * interactive controllers start once the window has finished its delayed
 * startup (gBrowser, SidebarController and CustomizableUI are ready then).
 *
 * Extensions from Nix (Flow Studio) are WebExtension directories in the
 * store, installed as built-in add-ons: they need no signature, show in
 * about:addons and may use privileged APIs. Firefox loads a built-in add-on
 * from its resource: URL on every start, so the URL is mapped here, before
 * the add-on manager starts; the engine installs or updates them later.
 */

export const FlowLoader = {
  started: false,
  extensions: [],

  start({ extensions = [] } = {}) {
    if (this.started) {
      return;
    }
    this.started = true;
    const res = Services.io
      .getProtocolHandler("resource")
      .QueryInterface(Ci.nsIResProtocolHandler);
    for (const ext of extensions) {
      try {
        const host = `flow-ext-${ext.id.toLowerCase().replace(/[^a-z0-9]+/g, "-")}`;
        const dir = Cc["@mozilla.org/file/local;1"].createInstance(Ci.nsIFile);
        dir.initWithPath(ext.path);
        res.setSubstitution(host, Services.io.newFileURI(dir));
        this.extensions.push({ ...ext, base: `resource://${host}/` });
      } catch (e) {
        console.error(`Firefox Flow: cannot map extension ${ext.id}`, e);
      }
    }
    Services.obs.addObserver(this, "browser-window-before-show");
    Services.obs.addObserver(this, "browser-delayed-startup-finished");
  },

  get engine() {
    const { FlowEngine } = ChromeUtils.importESModule(
      "chrome://flow/content/FlowEngine.sys.mjs"
    );
    if (!FlowEngine.initialized) {
      FlowEngine.init({ extensions: this.extensions });
    }
    return FlowEngine;
  },

  observe(win, topic) {
    try {
      if (topic === "browser-window-before-show") {
        this.engine.prepareWindow(win);
      } else if (topic === "browser-delayed-startup-finished") {
        this.engine.attachWindow(win);
      }
    } catch (e) {
      console.error("Firefox Flow:", e);
    }
  },
};
