/* Firefox Flow — where extension buttons live.
 *
 * An extension's toolbar button is a CustomizableUI widget. Flow adds three
 * toolbars of its own as real CustomizableUI areas, so a button placed there
 * keeps its popup, its badge and drag-and-drop in Customize mode:
 *
 *   sidebar-top      a strip above Sidebery, inside the panel
 *   sidebar-bottom   a strip below Sidebery, inside the panel
 *   bottom           a floating dock at the bottom edge, revealed like the bar
 *
 * The top bar (nav-bar, around the address field) and Firefox's extensions
 * menu are areas that already exist; they are part of the same map.
 *
 * Configuration: flow.placement, JSON {area: [extension id, ...]}, order is
 * display order. An extension that is not listed keeps wherever Firefox (or
 * the user in Customize mode) put it. One that was listed and is not any more
 * goes back to the extensions menu; flow.placement.applied remembers which. */

const CUI_URLS = [
  "moz-src:///browser/components/customizableui/CustomizableUI.sys.mjs",
  "resource:///modules/CustomizableUI.sys.mjs",
];

const APPLIED_PREF = "flow.placement.applied";
const MENU_AREA = "unified-extensions-area";
const URLBAR = "urlbar-container";
const XUL_STRIPS = [
  { key: "sidebar-top", id: "flow-strip-sidebar-top", label: "Flow: sidebar top strip" },
  { key: "sidebar-bottom", id: "flow-strip-sidebar-bottom", label: "Flow: sidebar bottom strip" },
  { key: "bottom", id: "flow-strip-bottom", label: "Flow: bottom dock" },
];

/* Studio-facing description of every place, in the order it lists them. */
export const AREAS = {
  "topbar-start": { label: "Top bar, before the address field", area: "nav-bar" },
  "topbar-end": { label: "Top bar, after the address field", area: "nav-bar" },
  "sidebar-top": { label: "Sidebar, top strip", area: "flow-strip-sidebar-top" },
  "sidebar-bottom": { label: "Sidebar, bottom strip", area: "flow-strip-sidebar-bottom" },
  bottom: { label: "Bottom dock", area: "flow-strip-bottom" },
  menu: { label: "Extensions menu", area: MENU_AREA },
};

const OURS = new Set(["nav-bar", ...XUL_STRIPS.map(s => s.id)]);

function loadCui() {
  for (const url of CUI_URLS) {
    try {
      return ChromeUtils.importESModule(url).CustomizableUI;
    } catch (e) {}
  }
  return null;
}

/* The widget id an extension's toolbar action gets. */
export function widgetId(extId) {
  let base;
  try {
    base = ChromeUtils.importESModule("resource://gre/modules/ExtensionCommon.sys.mjs")
      .ExtensionCommon.makeWidgetId(extId);
  } catch (e) {
    base = extId.toLowerCase().replace(/[^a-z0-9_-]/g, "_");
  }
  return `${base}-browser-action`;
}

export const FlowPlacement = {
  engine: null,
  cui: null,
  iconCache: new Map(),

  init(engine) {
    this.engine = engine;
    this.cui = loadCui();
    if (!this.cui) {
      engine.error("CustomizableUI is not available; extension placement is off");
    }
  },

  /* ── the declared layout ───────────────────────────────── */

  /* flow.placement → {area: [id]}, with unknown areas and repeats dropped
   * (an extension is in one place; the first mention wins). */
  map(text = this.engine?.config.placement) {
    let raw = {};
    try {
      raw = text ? JSON.parse(text) : {};
    } catch (e) {
      this.engine?.error("flow.placement is not valid JSON", e);
    }
    const seen = new Set();
    const out = {};
    for (const key of Object.keys(AREAS)) {
      const ids = Array.isArray(raw?.[key]) ? raw[key] : [];
      out[key] = ids.filter(id => {
        if (typeof id !== "string" || !id || seen.has(id)) {
          return false;
        }
        seen.add(id);
        return true;
      });
    }
    return out;
  },

  /* ── areas and toolbars ────────────────────────────────── */

  ensureAreas() {
    if (!this.cui) {
      return;
    }
    for (const { id } of XUL_STRIPS) {
      if (!this.cui.areas.includes(id)) {
        this.cui.registerArea(id, {
          type: this.cui.TYPE_TOOLBAR,
          legacy: false,
          defaultPlacements: [],
          defaultCollapsed: null,
        });
      }
    }
  },

  /* Create the strips in a window. Returns the toolbars; the caller removes
   * them when it detaches. */
  attach(win) {
    if (!this.cui) {
      return {};
    }
    this.ensureAreas();
    const doc = win.document;
    const make = ({ key, id, label }) => {
      const tb = doc.createXULElement("toolbar");
      tb.id = id;
      tb.className = "chromeclass-toolbar flow-strip";
      tb.setAttribute("flow-strip", key);
      tb.setAttribute("customizable", "true");
      tb.setAttribute("toolboxid", "navigator-toolbox");
      tb.setAttribute("toolbarname", label);
      tb.setAttribute("mode", "icons");
      tb.setAttribute("context", "toolbar-context-menu");
      return tb;
    };
    const [top, bottom, dock] = XUL_STRIPS.map(make);
    const sidebar = doc.getElementById("sidebar-box");
    sidebar?.insertBefore(top, sidebar.querySelector(":scope > stack"));
    sidebar?.append(bottom);
    doc.getElementById("browser")?.append(dock);
    for (const tb of [top, bottom, dock]) {
      if (tb.isConnected) {
        this.cui.registerToolbarNode(tb);
      }
    }
    return { top, bottom, dock };
  },

  /* ── applying ──────────────────────────────────────────── */

  /* Move the listed extensions' buttons where the map says. Buttons whose
   * extension has not started yet are skipped; apply() runs again when one
   * becomes ready. */
  apply() {
    const cui = this.cui;
    if (!cui) {
      return;
    }
    try {
      this.ensureAreas();
      const map = this.map();
      const managed = new Set(Object.values(map).flat());
      let previous = [];
      try {
        previous = JSON.parse(Services.prefs.getStringPref(APPLIED_PREF, "[]"));
      } catch (e) {}
      for (const id of previous) {
        const wid = widgetId(id);
        if (!managed.has(id) && OURS.has(cui.getPlacementOfWidget(wid)?.area)) {
          cui.addWidgetToArea(wid, MENU_AREA);
        }
      }

      const exists = id => !!cui.getWidget(widgetId(id));
      for (const key of ["sidebar-top", "sidebar-bottom", "bottom"]) {
        map[key].filter(exists).forEach((id, i) => cui.addWidgetToArea(widgetId(id), AREAS[key].area, i));
      }
      for (const id of map.menu.filter(exists)) {
        cui.addWidgetToArea(widgetId(id), MENU_AREA);
      }

      // The top bar: Flow's buttons go around the address field, everything
      // else keeps its order.
      const ours = new Set([...map["topbar-start"], ...map["topbar-end"]].map(widgetId));
      const rest = cui.getWidgetIdsInArea("nav-bar").filter(wid => !ours.has(wid));
      let at = rest.indexOf(URLBAR);
      if (at < 0) {
        at = rest.length;
      }
      const final = [
        ...rest.slice(0, at),
        ...map["topbar-start"].filter(exists).map(widgetId),
        ...rest.slice(at, at + 1),
        ...map["topbar-end"].filter(exists).map(widgetId),
        ...rest.slice(at + 1),
      ];
      final.forEach((wid, i) => {
        if (ours.has(wid)) {
          cui.addWidgetToArea(wid, "nav-bar", i);
        }
      });

      Services.prefs.setStringPref(APPLIED_PREF, JSON.stringify([...managed]));
    } catch (e) {
      this.engine.error("placing extensions failed", e);
    }
  },

  /* ── what the Studio shows ─────────────────────────────── */

  /* The Studio's key for the place a widget is in now. */
  areaOf(wid) {
    const place = this.cui?.getPlacementOfWidget(wid);
    if (!place) {
      return "menu";
    }
    if (place.area === "nav-bar") {
      const ids = this.cui.getWidgetIdsInArea("nav-bar");
      return ids.indexOf(wid) < ids.indexOf(URLBAR) ? "topbar-start" : "topbar-end";
    }
    const found = Object.entries(AREAS).find(([, a]) => a.area === place.area);
    return found ? found[0] : place.area === "widget-overflow-fixed-list" ? "menu" : "elsewhere";
  },

  async icon(policy) {
    const cached = this.iconCache.get(`${policy.id}@${policy.version}`);
    if (cached !== undefined) {
      return cached;
    }
    let data = "";
    try {
      const m = policy.extension.manifest;
      let icons = (m.browser_action || m.action || {}).default_icon || m.icons;
      if (typeof icons === "object" && icons) {
        const sizes = Object.keys(icons)
          .map(Number)
          .filter(Number.isFinite);
        const best = sizes.sort((a, b) => Math.abs(a - 32) - Math.abs(b - 32))[0];
        icons = icons[best] ?? Object.values(icons)[0];
      }
      if (typeof icons === "string") {
        const res = await fetch(policy.getURL(icons));
        const bytes = new Uint8Array(await res.arrayBuffer());
        if (bytes.length && bytes.length < 200000) {
          const type =
            res.headers.get("content-type")?.split(";")[0] ||
            (icons.endsWith(".svg") ? "image/svg+xml" : "image/png");
          let bin = "";
          for (let i = 0; i < bytes.length; i += 8192) {
            bin += String.fromCharCode(...bytes.subarray(i, i + 8192));
          }
          data = `data:${type};base64,${btoa(bin)}`;
        }
      }
    } catch (e) {
      this.engine.log(`no icon for ${policy.id}: ${e}`);
    }
    this.iconCache.set(`${policy.id}@${policy.version}`, data);
    return data;
  },

  /* Extensions that have a toolbar button, where each is, and the layout the
   * configuration declares. */
  async info() {
    const extensions = [];
    if (this.cui) {
      for (const policy of WebExtensionPolicy.getActiveExtensions()) {
        const wid = widgetId(policy.id);
        const m = policy.extension?.manifest;
        if (!(m?.browser_action || m?.action) || !this.cui.getWidget(wid)) {
          continue;
        }
        extensions.push({
          id: policy.id,
          name: policy.name,
          icon: await this.icon(policy),
          area: this.areaOf(wid),
        });
      }
    }
    extensions.sort((a, b) => a.name.localeCompare(b.name));
    return {
      available: !!this.cui,
      areas: Object.entries(AREAS).map(([id, a]) => ({ id, label: a.label })),
      declared: this.map(),
      extensions,
    };
  },

  /* Validate and store a layout (the user value of flow.placement). */
  set(map) {
    const clean = this.map(JSON.stringify(map || {}));
    const text = JSON.stringify(
      Object.fromEntries(Object.entries(clean).filter(([, ids]) => ids.length))
    );
    this.engine.set({ placement: text === "{}" ? "" : text });
  },
};
