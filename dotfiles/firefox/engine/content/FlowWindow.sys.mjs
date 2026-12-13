/* Firefox Flow — per-window controller.
 *
 * Owns the reveal state machines for the panel (Sidebery) and the toolbar,
 * the window-edge zones, the layout choice and Flow's keys. All of it is
 * expressed as attributes on the window root; the stylesheet does the
 * drawing:
 *
 *   flow                 present while Flow runs in this window
 *   flow-layout          compact | rail | docked | focus (resolved from auto)
 *   flow-density|material|motion   the configured look
 *   flow-sb, flow-tb, flow-bt   hidden | armed | peek | grace | open
 *                        (panel, toolbar, bottom dock)
 *   flow-rail            narrow | wide (Rail: resting column or expanded)
 *   flow-peek            the peek key is held: chrome and key guide show
 *   flow-guide           the key guide is toggled on
 *   flow-cmd             the address field is a centred command bar
 *   flow-sidebar         open | closed (whether a sidebar panel is loaded)
 *
 * Reveal model: the pointer rests in an edge zone (or on the rail) for
 * `dwell` ms before anything opens, so crossing the edge does nothing.
 * Leaving through the window's own top edge (or left edge in Compact) counts
 * as reaching for the chrome: it peeks, so an overshoot does not lose it.
 * Leaving starts `grace` ms; coming back within it cancels the hide. Holds
 * (an open menu or popup, keyboard focus, a drag) keep a visible panel out
 * regardless of the pointer. The panel key pins the panel open.
 */

import { FlowPlacement } from "chrome://flow/content/FlowPlacement.sys.mjs";

const XHTML = "http://www.w3.org/1999/xhtml";
const VISIBLE = new Set(["peek", "grace", "open"]);
const MODIFIER_ONLY = new Set(["Ctrl", "Alt"]);
const SIDEBERY_PANEL = "_3c078156-979c-498b-8990-85f7987dd929_-sidebar-action";

/* Popups that must not hold chrome open. */
function isTransientPopup(p) {
  return (
    p.localName === "tooltip" ||
    p.id === "aHTMLTooltip" ||
    p.id === "PopupAutoComplete" ||
    p.getAttribute("role") === "tooltip"
  );
}

class Reveal {
  constructor(fw, name) {
    this.fw = fw;
    this.name = name;
    this.state = "hidden";
    this.inZone = false;
    this.inPanel = false;
    this.holds = new Set();
    this.timer = 0;
  }

  get timing() {
    const c = this.fw.engine.config;
    return { dwell: c.dwell, grace: this.name === "sb" ? c.grace : c.toolbarGrace };
  }

  get visible() {
    return VISIBLE.has(this.state);
  }

  set(state, why) {
    if (state === this.state) {
      return;
    }
    const from = this.state;
    this.state = state;
    this.fw.onReveal(this, from, why);
  }

  clear() {
    if (this.timer) {
      this.fw.win.clearTimeout(this.timer);
      this.timer = 0;
    }
  }

  reset() {
    this.clear();
    this.inZone = false;
    this.inPanel = false;
    this.holds.clear();
    this.set("hidden", "reset");
  }

  zone(on) {
    this.inZone = on;
    if (on) {
      if (this.state === "hidden") {
        const { dwell } = this.timing;
        this.clear();
        if (dwell <= 0) {
          this.set("peek", "edge");
        } else {
          this.set("armed", "edge");
          this.timer = this.fw.win.setTimeout(() => {
            this.timer = 0;
            if (this.inZone && this.state === "armed") {
              this.set("peek", "dwell");
            }
          }, dwell);
        }
      } else if (this.state === "grace") {
        this.clear();
        this.set("peek", "back in time");
      }
    } else if (this.state === "armed") {
      this.clear();
      this.set("hidden", "left before the dwell");
    } else {
      this.maybeHide();
    }
  }

  panel(on) {
    this.inPanel = on;
    if (on) {
      if (this.state === "grace") {
        this.clear();
        this.set("peek", "back in time");
      }
    } else {
      this.maybeHide();
    }
  }

  hold(reason, on) {
    if (on) {
      if (this.holds.has(reason)) {
        return;
      }
      this.holds.add(reason);
      if (this.state === "grace") {
        this.clear();
        this.set("peek", `held: ${reason}`);
      }
    } else if (this.holds.delete(reason)) {
      this.maybeHide();
    }
  }

  maybeHide() {
    if (this.state !== "peek" || this.inZone || this.inPanel || this.holds.size) {
      return;
    }
    const { grace } = this.timing;
    this.clear();
    this.set("grace", "left");
    this.timer = this.fw.win.setTimeout(() => {
      this.timer = 0;
      if (this.state === "grace") {
        this.set("hidden", "grace ended");
      }
    }, grace);
  }

  /* Show without the pointer (keyboard, tab switch, overshoot); hides after
   * the grace unless the pointer or a hold keeps it. */
  peek(why, holdMs = 0) {
    if (this.state === "open") {
      return;
    }
    this.clear();
    this.set("peek", why);
    if (holdMs) {
      this.hold("flash", true);
      this.fw.win.clearTimeout(this.flashTimer);
      this.flashTimer = this.fw.win.setTimeout(() => this.hold("flash", false), holdMs);
    } else {
      this.maybeHide();
    }
  }

  pin(on, why) {
    this.clear();
    if (on) {
      this.set("open", why);
    } else if (this.inPanel || this.inZone || this.holds.size) {
      this.set("peek", why);
      this.maybeHide();
    } else {
      this.set("hidden", why);
    }
  }

  close(why) {
    this.clear();
    this.set("hidden", why);
  }
}

export class FlowWindow {
  /* Before the window is first shown: attributes only, so the stylesheet can
   * hide the chrome without a flash. The controller attaches later. */
  static prepare(win, engine) {
    const root = win.document.documentElement;
    const c = engine.config;
    root.setAttribute("flow", "");
    root.setAttribute("flow-layout", FlowWindow.resolveLayout(win, c));
    root.setAttribute("flow-sb", "hidden");
    root.setAttribute("flow-tb", "hidden");
    root.setAttribute("flow-bt", "hidden");
    root.setAttribute("flow-rail", "narrow");
    FlowWindow.applyLook(root, c);
  }

  static resolveLayout(win, c) {
    if (c.layout !== "auto") {
      return c.layout;
    }
    const w = win.innerWidth || win.outerWidth || 1200;
    return w < c.railAt ? "compact" : w < c.dockedAt ? "rail" : "docked";
  }

  static applyLook(root, c) {
    root.setAttribute("flow-density", c.density);
    root.setAttribute("flow-material", c.material);
    root.setAttribute("flow-motion", c.motion);
    root.toggleAttribute("flow-keyguide", c.keyGuide);
    root.setAttribute("flow-strip-align", c.stripAlign);
    root.setAttribute("flow-strip-rest", c.stripRest);
    root.toggleAttribute("flow-strip-sep", c.stripSeparator);
    root.setAttribute("flow-dock", c.bottomDock);
    root.style.setProperty("--flow-edge", `${c.edge}px`);
    root.style.setProperty("--flow-sbw", `${c.sidebarWidth}px`);
    root.style.setProperty("--flow-rail", `${c.railWidth}px`);
  }

  constructor(win, engine) {
    this.win = win;
    this.doc = win.document;
    this.root = this.doc.documentElement;
    this.engine = engine;
    this.sb = new Reveal(this, "sb");
    this.tb = new Reveal(this, "tb");
    this.bt = new Reveal(this, "bt");
    this.handlers = [];
    this.nodes = [];
    this.openPopups = new Set();
    this.peeking = false;
    this.peekTimer = 0;
    this.peekStart = null;
    this.railTimer = 0;
    this.cmd = false;
    this.focusInPanel = false;
    this.lastPointerDown = 0;
    this.railState = "narrow";
    this.layout = this.root.getAttribute("flow-layout") || "compact";

    this.$ = id => this.doc.getElementById(id);
    this.browserBox = this.$("browser");
    this.sidebarBox = this.$("sidebar-box");
    this.toolbox = this.$("navigator-toolbox");
    this.tabbox = this.$("tabbrowser-tabbox");

    this.build();
    this.listen();
    this.applyConfig(null);
    this.syncSidebar();
  }

  /* ── DOM ───────────────────────────────────────────────── */

  el(tag, id, parent, cls) {
    const n = this.doc.createElementNS(XHTML, tag);
    n.id = id;
    if (cls) {
      n.className = cls;
    }
    parent.append(n);
    this.nodes.push(n);
    return n;
  }

  build() {
    this.zoneLeft = this.el("div", "flow-zone-left", this.browserBox, "flow-zone");
    this.zoneTop = this.el("div", "flow-zone-top", this.browserBox, "flow-zone");
    this.zoneBottom = this.el("div", "flow-zone-bottom", this.browserBox, "flow-zone");
    this.scrim = this.el("div", "flow-scrim", this.browserBox);
    this.guide = this.el("div", "flow-keyguide", this.browserBox);
    this.secmark = this.el("div", "flow-secmark", this.tabbox);
    this.secmark.textContent = "Not secure";
    this.progress = this.el("div", "flow-progress", this.tabbox);
    const strips = FlowPlacement.attach(this.win);
    this.dock = strips.dock || null;
    this.nodes.push(...Object.values(strips));
    this.buildKeys();
  }

  /* Flow's keys: a keyset of our own placed before Firefox's, so a combo
   * Flow takes wins over the built-in one (the engine moves those away). */
  buildKeys() {
    this.keyset?.remove();
    const keyset = this.doc.createXULElement("keyset");
    keyset.id = "flow-keyset";
    for (const [action, shortcut] of Object.entries(this.engine.keymap.flow || {})) {
      const xul = this.engine.toXul(shortcut);
      if (!xul) {
        continue;
      }
      const key = this.doc.createXULElement("key");
      key.id = `flow-key-${action}`;
      key.setAttribute("modifiers", xul.modifiers);
      if (xul.key) {
        key.setAttribute("key", xul.key);
      } else {
        key.setAttribute("keycode", xul.keycode);
      }
      key.dataset.action = action;
      keyset.append(key);
    }
    const main = this.$("mainKeyset");
    if (main) {
      main.before(keyset);
    } else {
      this.root.append(keyset);
    }
    if (!this.keyset) {
      this.on(this.root, "command", e => {
        const action = e.target?.dataset?.action;
        if (e.target?.parentNode?.id === "flow-keyset" && action) {
          this.onAction(action);
        }
      });
    }
    this.keyset = keyset;
    this.renderGuide();
  }

  renderGuide() {
    const km = this.engine.keymap.flow || {};
    const label = s => this.engine.displayShortcut(s);
    const peek = { ctrl: "Ctrl", alt: "Alt" }[this.engine.config.peekKey];
    const tabs = [km.nextTab, km.prevTab].filter(Boolean);
    const rows = [
      [km.panel, "panel"],
      [tabs.length ? tabs : null, "next · previous tab"],
      ["Ctrl+L", "address"],
      [km.studio, "Flow Studio"],
      [km.keyGuide, "key guide"],
      [peek, "hold to peek"],
    ].filter(([k]) => k);
    this.guide.replaceChildren(
      ...rows.map(([keys, text]) => {
        const s = this.doc.createElementNS(XHTML, "span");
        const kbd = this.doc.createElementNS(XHTML, "kbd");
        const list = Array.isArray(keys) ? keys : [keys];
        list.forEach((k, i) => {
          if (i) {
            kbd.append(" ");
          }
          for (const part of (MODIFIER_ONLY.has(k) ? k : label(k)).split(" ")) {
            const b = this.doc.createElementNS(XHTML, "b");
            b.textContent = part;
            kbd.append(b);
          }
        });
        s.append(kbd, text);
        return s;
      })
    );
  }

  on(target, type, fn, opts) {
    if (!target) {
      return;
    }
    target.addEventListener(type, fn, opts);
    this.handlers.push([target, type, fn, opts]);
  }

  listen() {
    const w = this.win;
    // Edge zones. Leaving one through the window edge is an overshoot.
    this.on(this.zoneLeft, "mouseenter", () => this.allowed("sb") && this.sb.zone(true));
    this.on(this.zoneLeft, "mouseleave", e => {
      this.sb.zone(false);
      if (this.leftWindow(e, "left") && this.allowed("sb")) {
        this.sb.peek("overshoot");
      }
    });
    this.on(this.zoneLeft, "dragenter", () => this.allowed("sb") && this.sb.zone(true));
    this.on(this.zoneLeft, "dragleave", () => this.sb.zone(false));
    this.on(this.zoneTop, "mouseenter", () => this.allowed("tb") && this.tb.zone(true));
    this.on(this.zoneTop, "mouseleave", e => {
      this.tb.zone(false);
      if (this.leftWindow(e, "top") && this.allowed("tb")) {
        this.tb.peek("overshoot");
      }
    });

    // The bottom dock (extension buttons), revealed like the toolbar.
    this.on(this.zoneBottom, "mouseenter", () => this.allowed("bt") && this.bt.zone(true));
    this.on(this.zoneBottom, "mouseleave", e => {
      this.bt.zone(false);
      if (this.leftWindow(e, "bottom") && this.allowed("bt")) {
        this.bt.peek("overshoot");
      }
    });
    if (this.dock) {
      this.on(this.dock, "mouseenter", () => this.bt.panel(true));
      this.on(this.dock, "mouseleave", () => this.bt.panel(false));
    }

    // The panel. In Rail the visible rail is the zone as well as the panel.
    this.on(this.sidebarBox, "mouseenter", () => this.onPanelPointer(true));
    this.on(this.sidebarBox, "mouseleave", () => this.onPanelPointer(false));
    this.on(this.sidebarBox, "dragenter", e => {
      if (this.layout === "rail" && this.sb.state === "hidden") {
        this.sb.zone(true);
      }
      if (!this.sidebarBox.contains(e.relatedTarget)) {
        this.sb.hold("drag", true);
      }
    });
    this.on(this.sidebarBox, "dragleave", e => {
      if (!e.relatedTarget || !this.sidebarBox.contains(e.relatedTarget)) {
        this.sb.hold("drag", false);
        if (this.layout === "rail") {
          this.sb.zone(false);
        }
      }
    });
    for (const type of ["dragend", "drop"]) {
      this.on(w, type, () => this.sb.hold("drag", false), true);
    }

    // The toolbar.
    this.on(this.toolbox, "mouseenter", () => this.tb.panel(true));
    this.on(this.toolbox, "mouseleave", e => {
      this.tb.panel(false);
      if (this.leftWindow(e, "top") && this.tb.visible) {
        this.tb.peek("overshoot");
      }
    });
    this.on(this.toolbox, "focusin", e => this.onToolboxFocus(e, true));
    this.on(this.toolbox, "focusout", e => this.onToolboxFocus(e, false));

    // Keyboard focus inside the panel (F6, Tab) reveals and holds it. Focus
    // moves into the sidebar's own frames, so the window root sees it; the
    // outer document only shows it through activeElement.
    this.on(w, "pointerdown", () => (this.lastPointerDown = Date.now()), true);
    for (const type of ["focus", "focusin"]) {
      this.on(w.windowRoot, type, () => w.setTimeout(() => this.syncFocus(), 0), true);
    }

    // Native menus and panels (Sidebery's own menus are in-document).
    this.on(w, "popupshown", e => this.onPopup(e.target, true), true);
    this.on(w, "popuphidden", e => this.onPopup(e.target, false), true);

    // Keys. The window root also sees keys pressed in in-process frames,
    // such as the sidebar's own document around Sidebery.
    this.on(w.windowRoot, "keydown", e => this.onKeyDown(e), true);
    this.on(w.windowRoot, "keyup", e => this.onKeyUp(e), true);
    this.on(w, "blur", () => this.setPeek(false));
    // Anything else done with the peek key held cancels the peek.
    for (const type of ["mousedown", "wheel"]) {
      this.on(w.windowRoot, type, () => this.cancelPeek(), true);
    }
    this.on(w.windowRoot, "mousemove", e => this.onPeekMove(e), true);

    // Width decides the layout.
    this.on(w, "resize", () => {
      if (!this.resizeQueued) {
        this.resizeQueued = true;
        w.requestAnimationFrame(() => {
          this.resizeQueued = false;
          this.applyLayout();
        });
      }
    });

    // Customize mode shows Firefox's own chrome.
    this.on(w, "customizationstarting", () => {
      this.sb.reset();
      this.tb.reset();
      this.bt.reset();
    });

    this.on(this.scrim, "mousedown", () => this.focusContent());

    // The toolbox height places the panel below it (peek, Docked). The
    // command bar is a different shape, so it does not count.
    this.resizeObserver = new w.ResizeObserver(() => {
      if (!this.cmd) {
        const h = Math.round(this.toolbox.getBoundingClientRect().height);
        if (h > 0) {
          this.root.style.setProperty("--flow-toolbox-h", `${h}px`);
        }
      }
    });
    this.resizeObserver.observe(this.toolbox);

    // Whether a sidebar panel is open, and which.
    this.observer = new w.MutationObserver(() => this.syncSidebar());
    this.observer.observe(this.sidebarBox, {
      attributes: true,
      attributeFilter: ["hidden", "sidebarcommand"],
    });
  }

  /* Did the pointer leave the window through the given edge? */
  leftWindow(e, edge) {
    if (!this.engine.config.revealOnExit || e.relatedTarget) {
      return false;
    }
    if (edge === "bottom") {
      return e.clientY >= this.win.innerHeight - 1;
    }
    return edge === "top" ? e.clientY <= 0 : e.clientX <= 0;
  }

  destroy() {
    for (const [t, type, fn, opts] of this.handlers) {
      t.removeEventListener(type, fn, opts);
    }
    this.handlers = [];
    this.observer?.disconnect();
    this.resizeObserver?.disconnect();
    this.sb.clear();
    this.tb.clear();
    this.bt.clear();
    this.win.clearTimeout(this.peekTimer);
    this.win.clearTimeout(this.railTimer);
    this.keyset?.remove();
    for (const n of this.nodes) {
      n.remove();
    }
  }

  /* ── configuration and layout ──────────────────────────── */

  applyConfig(before) {
    const c = this.engine.config;
    FlowWindow.applyLook(this.root, c);
    const layoutChanged =
      !before ||
      before.layout !== c.layout ||
      before.railAt !== c.railAt ||
      before.dockedAt !== c.dockedAt;
    this.applyLayout(layoutChanged);
    if (before && before.peekKey !== c.peekKey) {
      this.renderGuide();
    }
  }

  applyLayout(force = false) {
    const next = FlowWindow.resolveLayout(this.win, this.engine.config);
    if (!force && next === this.layout) {
      return;
    }
    const prev = this.layout;
    this.layout = next;
    this.root.setAttribute("flow-layout", next);
    this.sb.reset();
    this.tb.reset();
    this.bt.reset();
    this.setRail("narrow");
    this.engine.log(`layout ${prev} → ${next} (${this.win.innerWidth}px)`);
    this.engine.broadcastSidebery(this.win);
  }

  /* Which controllers react to the pointer in the current layout. */
  allowed(name) {
    if (this.root.hasAttribute("customizing")) {
      return false;
    }
    const l = this.layout;
    if (l === "focus") {
      return false;
    }
    if (name === "sb") {
      return l !== "docked" && this.sidebarOpen;
    }
    if (name === "bt") {
      return this.engine.config.bottomDock === "reveal";
    }
    return !(l === "docked" && this.sidebarOpen);
  }

  /* Keyboard reveals work in every layout but Docked (always shown). */
  allowedKeys() {
    return (
      this.layout !== "docked" && this.sidebarOpen && !this.root.hasAttribute("customizing")
    );
  }

  get sidebarOpen() {
    return !!this.sidebarBox && !this.sidebarBox.hidden;
  }

  syncSidebar() {
    const open = this.sidebarOpen;
    this.root.setAttribute("flow-sidebar", open ? "open" : "closed");
    if (!open) {
      this.sb.reset();
    }
  }

  /* ── reveal plumbing ───────────────────────────────────── */

  onReveal(ctrl, from, why) {
    this.root.setAttribute(`flow-${ctrl.name}`, ctrl.state);
    if (ctrl.name === "sb") {
      this.syncRail();
      // The toolbar can come out with the panel (flow.reveal.toolbarWithPanel).
      if (this.engine.config.toolbarWithPanel && this.allowed("tb")) {
        if (ctrl.visible && !VISIBLE.has(from)) {
          this.tb.hold("panel", true);
          if (!this.tb.visible) {
            this.tb.peek("with the panel");
          }
        } else if (!ctrl.visible) {
          this.tb.hold("panel", false);
        }
      }
    }
    if (ctrl.name === "tb" && !ctrl.visible) {
      this.setCmd(false);
    }
    if (this.engine.config.debug) {
      this.engine.log(`${ctrl.name}: ${from} → ${ctrl.state} (${why})`);
    }
  }

  /* Rail: Sidebery's rows lose their tree indent and footer while the rail
   * rests. Widen at once; narrow only after the clip has closed. */
  syncRail() {
    if (this.layout !== "rail") {
      return;
    }
    this.win.clearTimeout(this.railTimer);
    if (this.sb.visible || this.peeking) {
      this.setRail("wide");
    } else if (this.sb.state === "hidden" || this.sb.state === "armed") {
      const exit = this.engine.config.motion === "off" ? 0 : 130;
      this.railTimer = this.win.setTimeout(() => {
        if (!this.sb.visible && !this.peeking) {
          this.setRail("narrow");
        }
      }, exit);
    }
  }

  setRail(state) {
    if (this.railState === state) {
      return;
    }
    this.railState = state;
    this.root.setAttribute("flow-rail", state);
    this.engine.broadcastSidebery(this.win);
  }

  onPanelPointer(inside) {
    if (this.layout === "rail") {
      if (inside) {
        if (this.sb.state === "hidden" || this.sb.state === "armed") {
          if (this.allowed("sb")) {
            this.sb.zone(true);
          }
        } else {
          this.sb.inZone = true;
          this.sb.panel(true);
        }
      } else {
        this.sb.inPanel = false;
        this.sb.zone(false);
      }
      return;
    }
    if (this.layout === "docked") {
      return;
    }
    this.sb.panel(inside);
  }

  onPopup(popup, shown) {
    if (!popup || isTransientPopup(popup)) {
      return;
    }
    if (shown) {
      this.openPopups.add(popup);
      for (const ctrl of [this.sb, this.tb, this.bt]) {
        if (ctrl.visible) {
          ctrl.hold("popup", true);
        }
      }
    } else {
      this.openPopups.delete(popup);
      if (!this.openPopups.size) {
        this.sb.hold("popup", false);
        this.tb.hold("popup", false);
        this.bt.hold("popup", false);
      }
    }
  }

  byMouse() {
    return Date.now() - this.lastPointerDown < 400;
  }

  onToolboxFocus(e, entering) {
    if (entering) {
      const keyboard = !this.byMouse();
      const wasHidden = !this.tb.visible;
      this.tb.hold("focus", true);
      if (this.tb.state === "hidden" || this.tb.state === "armed") {
        this.tb.peek("focus");
      }
      const inUrlbar = !!e.target.closest?.("#urlbar");
      if (
        inUrlbar &&
        keyboard &&
        this.engine.config.commandBar === "center" &&
        (wasHidden || this.layout === "docked")
      ) {
        this.setCmd(true);
      }
    } else if (!e.relatedTarget || !this.toolbox.contains(e.relatedTarget)) {
      this.setCmd(false);
      this.tb.hold("focus", false);
    }
  }

  /* A click in Sidebery also focuses it; that must not pin the panel, so
   * focus arriving while the pointer is on the panel does not count. */
  syncFocus() {
    if (this.win.closed) {
      return;
    }
    const inside = this.sidebarBox.contains(this.doc.activeElement);
    if (inside === this.focusInPanel) {
      return;
    }
    this.focusInPanel = inside;
    if (!inside) {
      this.sb.hold("focus", false);
      return;
    }
    if (this.byMouse() || this.sb.inPanel || this.sb.inZone) {
      return;
    }
    this.sb.hold("focus", true);
    if (!this.sb.visible && this.allowedKeys()) {
      this.sb.peek("focus");
    }
  }

  setCmd(on) {
    if (this.cmd === on) {
      return;
    }
    this.cmd = on;
    this.root.toggleAttribute("flow-cmd", on);
  }

  focusContent() {
    this.win.gBrowser?.selectedBrowser?.focus();
  }

  /* ── keys ──────────────────────────────────────────────── */

  get peekKeyName() {
    return { ctrl: "Control", alt: "Alt" }[this.engine.config.peekKey] || null;
  }

  /* Holding the peek key alone, with the pointer still, peeks the chrome and
   * shows the key guide. Any other key, a click, the wheel or moving the
   * pointer (Ctrl+click on a link) cancels it. */
  onKeyDown(e) {
    const name = this.peekKeyName;
    if (name && e.key === name) {
      if (!e.repeat && this.onlyModifier(e)) {
        this.win.clearTimeout(this.peekTimer);
        this.peekStart = null;
        this.peekArmed = true;
        this.peekTimer = this.win.setTimeout(() => {
          if (this.peekArmed) {
            this.setPeek(true);
          }
        }, this.engine.config.peekDelay);
      }
      return;
    }
    this.cancelPeek();
    if (e.key === "Escape" && !e.defaultPrevented) {
      this.onEscape(e);
    }
  }

  onlyModifier(e) {
    const n = this.peekKeyName;
    return (
      (n === "Control" || !e.ctrlKey) &&
      (n === "Alt" || !e.altKey) &&
      !e.shiftKey &&
      !e.metaKey
    );
  }

  onKeyUp(e) {
    if (e.key === this.peekKeyName) {
      this.cancelPeek();
    }
  }

  onPeekMove(e) {
    if (!this.peekArmed || this.peeking) {
      return;
    }
    if (!this.peekStart) {
      this.peekStart = [e.screenX, e.screenY];
    } else if (
      Math.abs(e.screenX - this.peekStart[0]) + Math.abs(e.screenY - this.peekStart[1]) >
      6
    ) {
      this.cancelPeek();
    }
  }

  cancelPeek() {
    this.peekArmed = false;
    this.win.clearTimeout(this.peekTimer);
    this.setPeek(false);
  }

  setPeek(on) {
    if (this.peeking === on) {
      return;
    }
    this.peeking = on;
    this.root.toggleAttribute("flow-peek", on);
    this.syncRail();
  }

  onAction(action) {
    switch (action) {
      case "panel":
        this.togglePanel();
        break;
      case "nextTab":
      case "prevTab":
        this.switchTab(action === "nextTab" ? 1 : -1);
        break;
      case "keyGuide":
        this.root.toggleAttribute("flow-guide");
        break;
      case "studio":
        this.engine.openStudio(this.win);
        break;
      default:
        this.engine.runAction?.(action, this.win);
    }
  }

  /* Next/previous tab in the list's order (Sidebery keeps Firefox's tab
   * order in step with its tree). Where the panel is away, it flashes so
   * the move is visible. */
  switchTab(dir) {
    const gb = this.win.gBrowser;
    if (!gb) {
      return;
    }
    gb.tabContainer.advanceSelectedTab(dir, true);
    const c = this.engine.config;
    if (
      c.flashOnTabSwitch &&
      this.allowedKeys() &&
      (this.layout === "compact" || this.layout === "focus") &&
      this.sb.state !== "open"
    ) {
      this.sb.peek("tab switch", 800);
    }
  }

  /* Esc only acts on Flow's own layers when focus is in the chrome: pages
   * keep Esc for their dialogs and players. */
  onEscape(e) {
    if (this.root.hasAttribute("flow-guide")) {
      this.root.removeAttribute("flow-guide");
    }
    const t = e.target;
    const urlbar = this.win.gURLBar;
    if (this.toolbox.contains(t) && t.closest?.("#urlbar")) {
      if (urlbar && !urlbar.view?.isOpen) {
        // Firefox reverts the field on the first Esc; leave on the next.
        this.win.setTimeout(() => {
          if (!urlbar.view?.isOpen && this.tb.holds.has("focus")) {
            this.focusContent();
          }
        }, 0);
      }
      return;
    }
    if (this.sidebarBox.contains(this.doc.activeElement) && this.sb.state === "open") {
      this.focusContent();
      this.sb.close("Esc");
    }
  }

  /* The panel key. Compact, Rail and Focus: pin the panel out, or put it
   * away. Docked never hides the panel, so the key moves focus into it and
   * back. With no sidebar open: open Sidebery first. */
  togglePanel() {
    if (!this.sidebarOpen) {
      const SC = this.win.SidebarController;
      Promise.resolve(SC?.show?.(SIDEBERY_PANEL))
        .then(() => this.layout !== "docked" && this.sb.pin(true, "panel key"))
        .catch(e => this.engine.error("opening Sidebery failed", e));
      return;
    }
    if (this.layout === "docked") {
      if (this.sidebarBox.contains(this.doc.activeElement)) {
        this.focusContent();
      } else {
        this.$("sidebar")?.focus();
      }
      return;
    }
    this.sb.pin(this.sb.state !== "open", "panel key");
  }

  describe() {
    return {
      layout: this.layout,
      width: this.win.innerWidth,
      sidebar: this.sidebarOpen ? this.sidebarBox.getAttribute("sidebarcommand") : null,
      sb: this.sb.state,
      tb: this.tb.state,
      bt: this.bt.state,
      rail: this.railState,
      peek: this.peeking,
      holds: { sb: [...this.sb.holds], tb: [...this.tb.holds], bt: [...this.bt.holds] },
    };
  }
}
