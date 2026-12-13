/* Firefox Flow — engine.
 *
 * One instance per Firefox process. It owns the configuration (flow.* prefs),
 * the keymap, the chrome stylesheet, the per-window controllers (FlowWindow)
 * and Flow's extensions (Flow Studio).
 *
 * Configuration: Nix writes every flow.* default with defaultPref() in the
 * wrapper's autoconfig, so the default branch is the Nix value. Flow Studio
 * and about:config write user values, which persist across restarts and win
 * over the Nix value until they are reset. The engine reads the merged value.
 *
 * Keymap (flow.keys, JSON): Flow's own actions, overrides for Firefox's keys
 * (by <key> id) and for extension commands (by add-on id and command name).
 * The user value holds only what differs from the Nix default; a binding set
 * to "" is removed. Shortcuts use the WebExtension notation ("Ctrl+Shift+K",
 * "Alt+Comma"), plus Slash, Semicolon, Minus, Equal and the brackets.
 *
 * Styles: index.css under <profile>/chrome/flow/ (live-linked from the nixconf
 * checkout) plus the Nix-generated <profile>/chrome/flow-palette.css. The
 * engine inlines the @import lines and loads the result into each browser
 * window as an author sheet, so the rules cascade with Firefox's own chrome
 * CSS instead of fighting it from the user level, and reloadStyles() applies
 * an edit without a restart.
 */

import { FlowWindow } from "chrome://flow/content/FlowWindow.sys.mjs";
import { FlowPlacement } from "chrome://flow/content/FlowPlacement.sys.mjs";
import { SideberyStore, SIDEBERY_ID } from "chrome://flow/content/SideberyStore.sys.mjs";

export { SIDEBERY_ID };

const lazy = {};
ChromeUtils.defineESModuleGetters(lazy, {
  AddonManager: "resource://gre/modules/AddonManager.sys.mjs",
  Management: "resource://gre/modules/Extension.sys.mjs",
  setTimeout: "resource://gre/modules/Timer.sys.mjs",
});

const ENUM = (values, def) => ({ type: "enum", values, def });
const INT = (min, max, def) => ({ type: "int", min, max, def });
const BOOL = def => ({ type: "bool", def });
const STR = def => ({ type: "string", def });

/* Key → pref name and type. Defaults here are a fallback only; Nix sets the
 * real defaults. Keep in sync with modules/desktop/firefox/default.nix. */
export const SCHEMA = {
  // Appearance
  layout: { pref: "flow.layout", ...ENUM(["auto", "compact", "rail", "docked", "focus"], "auto") },
  density: { pref: "flow.density", ...ENUM(["dense", "cosy", "roomy"], "cosy") },
  material: { pref: "flow.material", ...ENUM(["solid", "tonal", "glass"], "solid") },
  motion: { pref: "flow.motion", ...ENUM(["normal", "reduced", "off"], "normal") },
  sidebarWidth: { pref: "flow.sidebar.width", ...INT(200, 520, 280) },
  railWidth: { pref: "flow.rail.width", ...INT(40, 72, 48) },
  railAt: { pref: "flow.auto.rail", ...INT(480, 4000, 960) },
  dockedAt: { pref: "flow.auto.docked", ...INT(480, 6000, 1440) },
  containerMark: { pref: "flow.sidebery.containerMark", ...ENUM(["off", "dot", "bar"], "off") },
  treeGuides: { pref: "flow.sidebery.treeGuides", ...BOOL(false) },
  treeIndent: { pref: "flow.sidebery.treeIndent", ...INT(0, 32, 12) },
  closeButton: { pref: "flow.sidebery.closeButton", ...ENUM(["hover", "always", "never"], "hover") },
  pinnedStyle: { pref: "flow.sidebery.pinned", ...ENUM(["list", "grid", "sidebery"], "list") },
  // Behaviour
  dwell: { pref: "flow.reveal.dwell", ...INT(0, 1000, 60) },
  grace: { pref: "flow.reveal.grace", ...INT(0, 3000, 250) },
  toolbarGrace: { pref: "flow.reveal.toolbarGrace", ...INT(0, 3000, 350) },
  edge: { pref: "flow.reveal.edge", ...INT(2, 24, 6) },
  revealOnExit: { pref: "flow.reveal.onExit", ...BOOL(true) },
  toolbarWithPanel: { pref: "flow.reveal.toolbarWithPanel", ...BOOL(false) },
  commandBar: { pref: "flow.commandBar", ...ENUM(["center", "toolbar"], "center") },
  keyGuide: { pref: "flow.keyGuide", ...BOOL(true) },
  peekKey: { pref: "flow.peek.key", ...ENUM(["ctrl", "alt", "off"], "ctrl") },
  peekDelay: { pref: "flow.peek.delay", ...INT(150, 1500, 450) },
  flashOnTabSwitch: { pref: "flow.flashOnTabSwitch", ...BOOL(true) },
  // Extension buttons (see FlowPlacement)
  placement: { pref: "flow.placement", ...STR("") },
  stripAlign: { pref: "flow.strip.align", ...ENUM(["start", "center", "end", "spread"], "start") },
  stripRest: { pref: "flow.strip.rest", ...ENUM(["fit", "hidden"], "fit") },
  stripSeparator: { pref: "flow.strip.separator", ...BOOL(true) },
  bottomDock: { pref: "flow.strip.dock", ...ENUM(["reveal", "always"], "reveal") },
  // Integration
  trimToolbar: { pref: "flow.toolbar.trim", ...BOOL(true) },
  sideberyInject: { pref: "flow.sidebery.inject", ...BOOL(true) },
  sideberyCss: { pref: "flow.sidebery.extraCss", ...STR("") },
  debug: { pref: "flow.debug", ...BOOL(false) },
};

const KEYS_PREF = "flow.keys";
const KEYS_APPLIED_PREF = "flow.keys.applied";
const EXTENSIONS_PREF = "flow.extensions.installed";

/* Flow's own actions, in the order the Studio and the key guide list them. */
export const ACTIONS = {
  panel: "Show and pin the panel",
  nextTab: "Next tab",
  prevTab: "Previous tab",
  keyGuide: "Show the key guide",
  studio: "Open Flow Studio",
};

const FALLBACK_KEYS = {
  flow: {
    panel: "Ctrl+E",
    nextTab: "Ctrl+J",
    prevTab: "Ctrl+K",
    keyGuide: "Ctrl+Slash",
    studio: "Ctrl+Comma",
  },
  firefox: {},
  extensions: {},
};

/* Bumped when the one-time migrations change what they do. */
const TRIM_VERSION = 1;

/* Elements the stylesheet and the controllers rely on. A Firefox update that
 * renames one shows up in FlowEngine.status() and in the browser console; the
 * nixconf flake check greps the same IDs in omni.ja before a rebuild. */
const REQUIRED_IDS = [
  "browser",
  "navigator-toolbox",
  "nav-bar",
  "urlbar",
  "identity-box",
  "sidebar-box",
  "sidebar",
  "sidebar-splitter",
  "tabbrowser-tabbox",
  "mainKeyset",
];

/* ── shortcut notation ─────────────────────────────────── */

const MODS = ["Ctrl", "Alt", "Shift", "Meta"];
const MOD_ALIASES = {
  ctrl: "Ctrl",
  control: "Ctrl",
  accel: "Ctrl",
  macctrl: "Ctrl",
  alt: "Alt",
  option: "Alt",
  shift: "Shift",
  meta: "Meta",
  super: "Meta",
  command: "Meta",
  os: "Meta",
};
/* Named keys that XUL matches by character. */
const CHARS = {
  Comma: ",",
  Period: ".",
  Slash: "/",
  Semicolon: ";",
  Minus: "-",
  Equal: "=",
  BracketLeft: "[",
  BracketRight: "]",
  Backslash: "\\",
  Quote: "'",
  Backquote: "`",
};
const CHAR_NAMES = Object.fromEntries(Object.entries(CHARS).map(([n, c]) => [c, n]));
/* Named keys that XUL matches by key code. */
const CODES = {
  Space: "VK_SPACE",
  Enter: "VK_RETURN",
  Escape: "VK_ESCAPE",
  Tab: "VK_TAB",
  Backspace: "VK_BACK",
  Delete: "VK_DELETE",
  Insert: "VK_INSERT",
  Home: "VK_HOME",
  End: "VK_END",
  PageUp: "VK_PAGE_UP",
  PageDown: "VK_PAGE_DOWN",
  Up: "VK_UP",
  Down: "VK_DOWN",
  Left: "VK_LEFT",
  Right: "VK_RIGHT",
};
const CODE_NAMES = Object.fromEntries(Object.entries(CODES).map(([n, c]) => [c, n]));
const PRETTY = {
  ...CHARS,
  Up: "↑",
  Down: "↓",
  Left: "←",
  Right: "→",
  PageUp: "PgUp",
  PageDown: "PgDn",
  Escape: "Esc",
};
const KEY_NAMES = new Set([...Object.keys(CHARS), ...Object.keys(CODES)]);

function canonKey(k) {
  if (!k) {
    return null;
  }
  if (k.length === 1) {
    return CHAR_NAMES[k] || (k === " " ? "Space" : k.toUpperCase());
  }
  if (/^F([1-9]|1[0-9]|2[0-4])$/i.test(k)) {
    return k.toUpperCase();
  }
  for (const name of KEY_NAMES) {
    if (name.toLowerCase() === k.toLowerCase()) {
      return name;
    }
  }
  if (/^Numpad[0-9]$/i.test(k)) {
    return `Numpad${k.slice(-1)}`;
  }
  return null;
}

/* "ctrl+shift+k" → "Ctrl+Shift+K"; null when it is not a shortcut. */
export function canonShortcut(s) {
  if (typeof s !== "string" || !s.trim()) {
    return null;
  }
  const parts = s.split("+").map(p => p.trim());
  // "Ctrl++" style: an empty last part means the plus key, which we do not use.
  const key = canonKey(parts.pop());
  if (!key) {
    return null;
  }
  const mods = new Set();
  for (const p of parts) {
    const m = MOD_ALIASES[p.toLowerCase()];
    if (!m) {
      return null;
    }
    mods.add(m);
  }
  return [...MODS.filter(m => mods.has(m)), key].join("+");
}

/* A <key> element → canonical shortcut (null for keys we cannot express). */
function fromXulKey(el) {
  const mods = (el.getAttribute("modifiers") || "")
    .split(/[\s,]+/)
    .map(m => (m === "access" ? "alt" : m))
    .filter(m => m && m !== "any");
  let key = null;
  const ch = el.getAttribute("key");
  const code = el.getAttribute("keycode");
  if (ch) {
    key = canonKey(ch);
  } else if (code) {
    key = CODE_NAMES[code] || (/^VK_F\d+$/.test(code) ? code.slice(3) : null);
  }
  if (!key) {
    return null;
  }
  return canonShortcut([...mods, key].join("+"));
}

/* ── prefs ─────────────────────────────────────────────── */

function readPref(spec, branch = Services.prefs) {
  try {
    switch (spec.type) {
      case "int": {
        const v = branch.getIntPref(spec.pref, spec.def);
        return Math.min(spec.max, Math.max(spec.min, v));
      }
      case "bool":
        return branch.getBoolPref(spec.pref, spec.def);
      case "enum": {
        const v = branch.getStringPref(spec.pref, spec.def);
        return spec.values.includes(v) ? v : spec.def;
      }
      default:
        return branch.getStringPref(spec.pref, spec.def);
    }
  } catch (e) {
    return spec.def;
  }
}

function readJson(text, fallback) {
  try {
    return text ? JSON.parse(text) : fallback;
  } catch (e) {
    return fallback;
  }
}

function readFileSync(path) {
  const file = Cc["@mozilla.org/file/local;1"].createInstance(Ci.nsIFile);
  file.initWithPath(path);
  if (!file.exists()) {
    return null;
  }
  const fis = Cc["@mozilla.org/network/file-input-stream;1"].createInstance(
    Ci.nsIFileInputStream
  );
  fis.init(file, -1, 0, 0);
  const cis = Cc["@mozilla.org/intl/converter-input-stream;1"].createInstance(
    Ci.nsIConverterInputStream
  );
  cis.init(fis, "UTF-8", 0, 0);
  let out = "";
  const str = {};
  while (cis.readString(0xffffffff, str) !== 0) {
    out += str.value;
  }
  cis.close();
  return out;
}

/* Keymaps merge per binding: `over` wins, sections and extensions combine. */
function mergeKeys(base, over) {
  const out = {
    flow: { ...base?.flow, ...over?.flow },
    firefox: { ...base?.firefox, ...over?.firefox },
    extensions: {},
  };
  for (const id of new Set([
    ...Object.keys(base?.extensions || {}),
    ...Object.keys(over?.extensions || {}),
  ])) {
    out.extensions[id] = { ...base?.extensions?.[id], ...over?.extensions?.[id] };
  }
  return out;
}

export const FlowEngine = {
  VERSION: "2.0.0",
  SCHEMA,
  ACTIONS,
  initialized: false,
  extensions: [],
  windows: new Map(),
  listeners: new Set(),
  config: {},
  keymap: FALLBACK_KEYS,
  logBuffer: [],
  missingIds: null,
  styles: { ok: false, css: "", uri: "", error: "", files: [] },

  init({ extensions = [] } = {}) {
    if (this.initialized) {
      return;
    }
    this.initialized = true;
    this.extensions = extensions;
    this.config = this.readConfig();
    this.keymap = this.readKeys();
    this.migrate();
    FlowPlacement.init(this);
    Services.prefs.addObserver("flow.", this);
    this.readStyles();
    this.registerActors();
    this.log(`engine ${this.VERSION} started`);
    // The add-on manager is up before the first window; extensions start
    // around it, so their shortcuts are applied as each one becomes ready.
    Services.tm.dispatchToMainThread(() => {
      this.installExtensions();
      this.watchExtensions();
      this.syncSidebery();
    });
  },

  /* ── configuration ─────────────────────────────────────── */

  readConfig() {
    const cfg = {};
    for (const [key, spec] of Object.entries(SCHEMA)) {
      cfg[key] = readPref(spec);
    }
    return cfg;
  },

  defaults() {
    const branch = Services.prefs.getDefaultBranch("");
    const cfg = {};
    for (const [key, spec] of Object.entries(SCHEMA)) {
      cfg[key] = readPref(spec, branch);
    }
    return cfg;
  },

  /* Keys whose current value is a user value (Studio or about:config). */
  overrides() {
    return Object.keys(SCHEMA).filter(k => Services.prefs.prefHasUserValue(SCHEMA[k].pref));
  },

  /* Write user values. Unknown keys and invalid values are ignored; a value
   * equal to the default clears the user value instead. */
  set(partial) {
    const defaults = this.defaults();
    for (const [key, value] of Object.entries(partial || {})) {
      const spec = SCHEMA[key];
      if (!spec) {
        continue;
      }
      let v;
      if (spec.type === "int" && Number.isFinite(Number(value))) {
        v = Math.round(Math.min(spec.max, Math.max(spec.min, Number(value))));
      } else if (spec.type === "bool") {
        v = !!value;
      } else if (spec.type === "enum" && spec.values.includes(value)) {
        v = value;
      } else if (spec.type === "string") {
        v = String(value ?? "");
      } else {
        continue;
      }
      if (v === defaults[key]) {
        Services.prefs.clearUserPref(spec.pref);
      } else if (spec.type === "int") {
        Services.prefs.setIntPref(spec.pref, v);
      } else if (spec.type === "bool") {
        Services.prefs.setBoolPref(spec.pref, v);
      } else {
        Services.prefs.setStringPref(spec.pref, v);
      }
    }
  },

  /* Clear user values so the Nix defaults apply again. */
  reset(keys = Object.keys(SCHEMA)) {
    for (const key of keys) {
      if (SCHEMA[key]) {
        Services.prefs.clearUserPref(SCHEMA[key].pref);
      }
    }
  },

  observe(_subject, topic, data) {
    if (topic !== "nsPref:changed" || !data.startsWith("flow.")) {
      return;
    }
    const isKeys = data === KEYS_PREF;
    if (!isKeys && !Object.values(SCHEMA).some(s => s.pref === data)) {
      return;
    }
    this._dirtyKeys ||= isKeys;
    // Several prefs usually change together (a Studio profile): coalesce.
    if (this._pending) {
      return;
    }
    this._pending = true;
    Services.tm.dispatchToMainThread(() => {
      this._pending = false;
      const before = this.config;
      this.config = this.readConfig();
      const keysChanged = this._dirtyKeys || before.peekKey !== this.config.peekKey;
      this._dirtyKeys = false;
      if (keysChanged) {
        this.keymap = this.readKeys();
      }
      for (const fw of this.windows.values()) {
        fw.applyConfig(before);
        if (keysChanged) {
          fw.buildKeys();
          this.applyFirefoxKeys(fw.win);
        }
      }
      if (keysChanged) {
        this.applyExtensionKeys();
      }
      if (before.pinnedStyle !== this.config.pinnedStyle) {
        this.syncSidebery();
      }
      if (before.placement !== this.config.placement) {
        FlowPlacement.apply();
      }
      this.broadcastSidebery();
      this.notify("config");
    });
  },

  addListener(fn) {
    this.listeners.add(fn);
  },
  removeListener(fn) {
    this.listeners.delete(fn);
  },
  notify(what, detail) {
    for (const fn of this.listeners) {
      try {
        fn(what, detail);
      } catch (e) {
        this.error("listener failed", e);
      }
    }
  },

  /* ── keymap ────────────────────────────────────────────── */

  keysDefault() {
    const text = Services.prefs.getDefaultBranch("").getStringPref(KEYS_PREF, "");
    return mergeKeys(FALLBACK_KEYS, readJson(text, {}));
  },

  keysUser() {
    if (!Services.prefs.prefHasUserValue(KEYS_PREF)) {
      return { flow: {}, firefox: {}, extensions: {} };
    }
    return mergeKeys({}, readJson(Services.prefs.getStringPref(KEYS_PREF, ""), {}));
  },

  readKeys() {
    const km = mergeKeys(this.keysDefault(), this.keysUser());
    // The Studio key needs the Studio.
    if (!this.studioExtension()) {
      km.flow.studio = "";
    }
    return km;
  },

  /* Replace the user keymap (the Studio sends only what differs from the
   * Nix default; an empty object brings the Nix keymap back). */
  setKeys(user) {
    const clean = mergeKeys({}, user || {});
    for (const section of ["flow", "firefox"]) {
      for (const [k, v] of Object.entries(clean[section])) {
        if (v !== "" && !canonShortcut(v)) {
          throw new Error(`invalid shortcut for ${k}: ${v}`);
        }
      }
    }
    const empty =
      !Object.keys(clean.flow).length &&
      !Object.keys(clean.firefox).length &&
      !Object.keys(clean.extensions).length;
    if (empty) {
      Services.prefs.clearUserPref(KEYS_PREF);
    } else {
      Services.prefs.setStringPref(KEYS_PREF, JSON.stringify(clean));
    }
  },

  toXul(shortcut) {
    const c = canonShortcut(shortcut);
    if (!c) {
      return null;
    }
    const parts = c.split("+");
    const key = parts.pop();
    const modifiers = parts
      .map(m => ({ Ctrl: "accel", Alt: "alt", Shift: "shift", Meta: "meta" })[m])
      .join(",");
    if (CODES[key]) {
      return { modifiers, keycode: CODES[key] };
    }
    if (/^F\d+$/.test(key)) {
      return { modifiers, keycode: `VK_${key}` };
    }
    return { modifiers, key: CHARS[key] || key };
  },

  displayShortcut(shortcut) {
    const c = canonShortcut(shortcut) || String(shortcut || "");
    return c
      .split("+")
      .map(p => PRETTY[p] || p)
      .join(" ");
  },

  /* Firefox's own keys: rebind or disable by id, per window. The originals
   * are kept on the window so a later change (or removal) restores them.
   * A keyset is read once when it is inserted, so changed keysets are
   * re-inserted for the new keys to take effect. */
  applyFirefoxKeys(win) {
    const doc = win.document;
    const orig = (win.__flowKeyOrig ||= new Map());
    const want = this.keymap.firefox || {};
    const touched = new Set();
    const attrs = ["modifiers", "key", "keycode", "disabled"];
    for (const [id, saved] of orig) {
      if (id in want) {
        continue;
      }
      const el = doc.getElementById(id);
      if (el) {
        for (const a of attrs) {
          if (saved[a] == null) {
            el.removeAttribute(a);
          } else {
            el.setAttribute(a, saved[a]);
          }
        }
        touched.add(el.parentNode);
      }
      orig.delete(id);
    }
    for (const [id, shortcut] of Object.entries(want)) {
      const el = doc.getElementById(id);
      if (el?.localName !== "key") {
        continue;
      }
      if (!orig.has(id)) {
        orig.set(id, Object.fromEntries(attrs.map(a => [a, el.getAttribute(a)])));
      }
      const xul = shortcut ? this.toXul(shortcut) : null;
      if (!xul) {
        el.setAttribute("disabled", "true");
      } else {
        el.removeAttribute("disabled");
        el.setAttribute("modifiers", xul.modifiers);
        if (xul.key) {
          el.setAttribute("key", xul.key);
          el.removeAttribute("keycode");
        } else {
          el.setAttribute("keycode", xul.keycode);
          el.removeAttribute("key");
        }
      }
      touched.add(el.parentNode);
    }
    for (const keyset of touched) {
      if (keyset?.parentNode) {
        const parent = keyset.parentNode;
        const next = keyset.nextSibling;
        keyset.remove();
        parent.insertBefore(keyset, next);
      }
    }
  },

  /* Extension commands: set what the keymap says, and put back the default
   * of any command the keymap no longer mentions. Firefox stores the change
   * like a manual one in about:addons → Manage Extension Shortcuts. */
  async applyExtensionKeys(onlyId = null) {
    const want = this.keymap.extensions || {};
    const applied = readJson(Services.prefs.getStringPref(KEYS_APPLIED_PREF, ""), {});
    let changed = false;
    for (const id of new Set([...Object.keys(want), ...Object.keys(applied)])) {
      if (onlyId && id !== onlyId) {
        continue;
      }
      const sc = WebExtensionPolicy.getByID(id)?.extension?.shortcuts;
      if (!sc) {
        continue;
      }
      try {
        const commands = await sc.allCommands();
        const current = Object.fromEntries(commands.map(c => [c.name, c.shortcut || ""]));
        const wanted = want[id] || {};
        for (const name of applied[id] || []) {
          if (!(name in wanted) && name in current) {
            await sc.resetCommand(name);
          }
        }
        for (const [name, shortcut] of Object.entries(wanted)) {
          const target = shortcut ? canonShortcut(shortcut) : "";
          if (!(name in current) || target == null) {
            continue;
          }
          if ((canonShortcut(current[name]) || "") !== target) {
            await sc.updateCommand({ name, shortcut: target });
          }
        }
        const names = Object.keys(wanted).filter(n => n in current);
        if (names.length) {
          applied[id] = names;
        } else {
          delete applied[id];
        }
        changed = true;
      } catch (e) {
        this.error(`applying shortcuts for ${id} failed`, e);
      }
    }
    if (changed) {
      Services.prefs.setStringPref(KEYS_APPLIED_PREF, JSON.stringify(applied));
      this.notify("keys");
    }
  },

  watchExtensions() {
    try {
      this._onExtReady = (_event, extension) => {
        if (extension?.id && this.keymap.extensions?.[extension.id]) {
          this.applyExtensionKeys(extension.id);
        }
        // Its toolbar button exists now: put it where the layout says.
        if (extension?.id && this.windows.size) {
          FlowPlacement.apply();
        }
      };
      lazy.Management.on("ready", this._onExtReady);
    } catch (e) {
      this.error("watching extensions failed", e);
    }
    this.applyExtensionKeys();
  },

  /* Every shortcut in the window, with its owner, and the combos owned twice.
   * Pages can still take a combo before the chrome sees it; that is not
   * visible from here. */
  async bindings(win = Services.wm.getMostRecentWindow("navigator:browser")) {
    const list = [];
    const doc = win?.document;
    if (doc) {
      for (const el of doc.querySelectorAll("keyset > key")) {
        const ks = el.parentNode.id || "";
        if (ks === "flow-keyset" || ks.startsWith("ext-keyset-id-")) {
          continue;
        }
        if (el.getAttribute("disabled") === "true" || !el.id) {
          continue;
        }
        const shortcut = fromXulKey(el);
        if (!shortcut) {
          continue;
        }
        const menu = doc.querySelector(`[key="${win.CSS.escape(el.id)}"]`);
        const label =
          menu?.getAttribute("label") ||
          el.getAttribute("command") ||
          el.getAttribute("data-l10n-id") ||
          el.id;
        list.push({ owner: "firefox", id: el.id, label, shortcut });
      }
    }
    for (const [id, shortcut] of Object.entries(this.keymap.flow || {})) {
      const c = canonShortcut(shortcut);
      if (c) {
        list.push({ owner: "flow", id, label: ACTIONS[id] || id, shortcut: c });
      }
    }
    for (const policy of WebExtensionPolicy.getActiveExtensions()) {
      const sc = policy.extension?.shortcuts;
      if (!sc) {
        continue;
      }
      try {
        for (const c of await sc.allCommands()) {
          const s = canonShortcut(c.shortcut);
          if (s) {
            list.push({
              owner: "extension",
              ext: policy.id,
              extName: policy.name,
              id: c.name,
              label: c.description || c.name,
              shortcut: s,
            });
          }
        }
      } catch (e) {}
    }
    const by = new Map();
    for (const b of list) {
      by.set(b.shortcut, [...(by.get(b.shortcut) || []), b]);
    }
    const conflicts = [...by.entries()]
      .filter(([, owners]) => owners.length > 1)
      .map(([shortcut, owners]) => ({ shortcut, owners }));
    return { list, conflicts };
  },

  /* Every command of every extension (for the Studio's shortcut editor). */
  async extensionCommands() {
    const out = [];
    for (const policy of WebExtensionPolicy.getActiveExtensions()) {
      const ext = policy.extension;
      if (!ext?.shortcuts || !ext.manifest?.commands) {
        continue;
      }
      try {
        const commands = await ext.shortcuts.allCommands();
        out.push({
          id: policy.id,
          name: policy.name,
          commands: commands.map(c => ({
            name: c.name,
            description: c.description || c.name,
            shortcut: canonShortcut(c.shortcut) || "",
            default:
              canonShortcut(
                ext.manifest.commands[c.name]?.suggested_key?.linux ||
                  ext.manifest.commands[c.name]?.suggested_key?.default
              ) || "",
          })),
        });
      } catch (e) {}
    }
    return out.sort((a, b) => a.name.localeCompare(b.name));
  },

  /* ── styles ────────────────────────────────────────────── */

  get chromeDir() {
    return PathUtils.join(PathUtils.profileDir, "chrome");
  },

  /* Read a stylesheet and inline its @import url("x.css") lines, one level
   * deep (index.css → parts). Relative URLs are not supported in the parts. */
  readCss(path, depth = 0) {
    const text = readFileSync(path);
    if (text == null) {
      this.styles.files.push(`${path} (missing)`);
      return `/* Firefox Flow: missing ${path} */\n`;
    }
    this.styles.files.push(path);
    if (depth > 1) {
      return text;
    }
    const dir = PathUtils.parent(path);
    return text.replace(/@import\s+url\(\s*["']?([^"')]+)["']?\s*\)\s*;/g, (_m, name) =>
      this.readCss(PathUtils.join(dir, name), depth + 1)
    );
  },

  readStyles() {
    this.styles = { ok: false, css: "", uri: "", error: "", files: [] };
    try {
      // A profile without the Flow stylesheet keeps Firefox's own chrome.
      const index = PathUtils.join(this.chromeDir, "flow", "index.css");
      if (!readFileSync(index)) {
        this.styles.error = `${index} is missing`;
        return;
      }
      this.styles.ok = true;
      const palette = this.readCss(PathUtils.join(this.chromeDir, "flow-palette.css"), 2);
      const main = this.readCss(index);
      this.styles.css = `${palette}\n${main}`;
      this.styles.uri = "data:text/css;charset=utf-8," + encodeURIComponent(this.styles.css);
      this.sideberyCssText = this.readCss(
        PathUtils.join(this.chromeDir, "flow", "sidebery.css"),
        2
      );
      this.paletteText = palette;
    } catch (e) {
      this.styles.error = String(e);
      this.error("reading styles failed", e);
    }
  },

  applyStyles(win) {
    const utils = win.windowUtils;
    if (win.__flowSheet) {
      try {
        utils.removeSheetUsingURIString(win.__flowSheet, utils.AUTHOR_SHEET);
      } catch (e) {}
      win.__flowSheet = null;
    }
    if (this.styles.uri) {
      utils.loadSheetUsingURIString(this.styles.uri, utils.AUTHOR_SHEET);
      win.__flowSheet = this.styles.uri;
    }
  },

  /* Re-read the CSS from disk and apply it everywhere (Studio: "Reload"). */
  reloadStyles() {
    this.readStyles();
    for (const win of this.browserWindows()) {
      this.applyStyles(win);
    }
    this.broadcastSidebery();
    this.log(`styles reloaded (${this.styles.css.length} bytes)`);
    this.notify("styles");
    return { ok: this.styles.ok, bytes: this.styles.css.length, error: this.styles.error };
  },

  /* ── windows ───────────────────────────────────────────── */

  *browserWindows() {
    for (const win of Services.wm.getEnumerator("navigator:browser")) {
      if (!win.closed && win.__flowPrepared) {
        yield win;
      }
    }
  },

  /* Popup windows opened without a toolbar keep Firefox's own chrome. */
  isEligible(win) {
    if (!this.styles.ok) {
      return false;
    }
    const hidden = win.document.documentElement.getAttribute("chromehidden") || "";
    return !/\btoolbar\b/.test(hidden);
  },

  prepareWindow(win) {
    if (win.__flowPrepared || !this.isEligible(win)) {
      return;
    }
    win.__flowPrepared = true;
    try {
      this.applyStyles(win);
      FlowWindow.prepare(win, this);
    } catch (e) {
      this.error("preparing a window failed", e);
    }
  },

  attachWindow(win) {
    if (!this.isEligible(win)) {
      return;
    }
    this.prepareWindow(win);
    if (this.windows.has(win)) {
      return;
    }
    try {
      const fw = new FlowWindow(win, this);
      this.windows.set(win, fw);
      win.addEventListener(
        "unload",
        () => {
          fw.destroy();
          this.windows.delete(win);
        },
        { once: true }
      );
      this.checkSelectors(win);
      this.applyFirefoxKeys(win);
      this.trimToolbar(win);
      // The strips exist now, so the buttons can go into them.
      FlowPlacement.apply();
      this.notify("window");
    } catch (e) {
      this.error("attaching a window failed", e);
    }
  },

  checkSelectors(win) {
    if (this.missingIds) {
      return;
    }
    this.missingIds = REQUIRED_IDS.filter(id => !win.document.getElementById(id));
    if (this.missingIds.length) {
      this.error(
        `chrome elements missing: ${this.missingIds.join(", ")} — Firefox changed its UI; Flow styles may misbehave`
      );
    }
  },

  /* ── extensions from Nix (Flow Studio) ─────────────────── */

  /* Built-in add-ons: Firefox installs one again only when the version
   * changes, so Nix stamps the version from the content. One that Nix no
   * longer lists is disabled (Firefox cannot uninstall a built-in). */
  async installExtensions() {
    const declared = new Set();
    for (const ext of this.extensions) {
      declared.add(ext.id);
      try {
        await lazy.AddonManager.maybeInstallBuiltinAddon(ext.id, ext.version, ext.base);
        const addon = await lazy.AddonManager.getAddonByID(ext.id);
        if (addon && !addon.isActive && !addon.userDisabled && addon.appDisabled) {
          this.error(`${ext.id} is installed but Firefox disabled it`);
        }
      } catch (e) {
        this.error(`installing ${ext.id} failed`, e);
      }
    }
    const before = readJson(Services.prefs.getStringPref(EXTENSIONS_PREF, ""), []);
    for (const id of before) {
      if (!declared.has(id)) {
        try {
          await (await lazy.AddonManager.getAddonByID(id))?.disable();
        } catch (e) {
          this.error(`disabling ${id} failed`, e);
        }
      }
    }
    Services.prefs.setStringPref(EXTENSIONS_PREF, JSON.stringify([...declared]));
  },

  studioExtension() {
    return this.extensions.find(e => e.page) || null;
  },

  openStudio(win = Services.wm.getMostRecentWindow("navigator:browser"), section = "") {
    const ext = this.studioExtension();
    const policy = ext && WebExtensionPolicy.getByID(ext.id);
    if (!policy?.active) {
      win?.BrowserAddonUI?.openAddonsMgr("addons://list/extension");
      return;
    }
    const url = policy.getURL(ext.page) + (section ? `#${section}` : "");
    win.switchToTabHavingURI(url, true, {
      ignoreFragment: "whenComparingAndReplace",
      triggeringPrincipal: Services.scriptSecurityManager.getSystemPrincipal(),
    });
  },

  /* ── one-time migrations ───────────────────────────────── */

  /* Prefs of earlier versions: the Studio's Sidebery backup moved to the
   * engine; the Sidebery rebind became part of the keymap. */
  migrate() {
    const old = "flow.studio.sideberyBackup";
    if (Services.prefs.prefHasUserValue(old)) {
      if (!Services.prefs.prefHasUserValue("flow.sidebery.backup")) {
        Services.prefs.setStringPref(
          "flow.sidebery.backup",
          Services.prefs.getStringPref(old, "")
        );
      }
      Services.prefs.clearUserPref(old);
    }
    for (const gone of ["flow.sidebery.rebound", "flow.sidebery.rebind", "flow.studio.shortcut"]) {
      Services.prefs.clearUserPref(gone);
    }
  },

  /* Trim the toolbar to back, forward, reload, the address field, downloads
   * (auto-hides) and the extensions button. Extension buttons move into the
   * extensions panel, other buttons into the customize palette. Runs once per
   * profile; later customisations are left alone. */
  trimToolbar(win) {
    if (!this.config.trimToolbar) {
      return;
    }
    if (Services.prefs.getIntPref("flow.toolbar.trimmed", 0) >= TRIM_VERSION) {
      return;
    }
    const CUI = win.CustomizableUI;
    if (!CUI) {
      return;
    }
    try {
      Services.prefs.setStringPref(
        "flow.toolbar.backup",
        Services.prefs.getStringPref("browser.uiCustomization.state", "")
      );
      const keep = new Set([
        "back-button",
        "forward-button",
        "stop-reload-button",
        "urlbar-container",
        "downloads-button",
        "unified-extensions-button",
      ]);
      let moved = 0;
      for (const id of CUI.getWidgetIdsInArea(CUI.AREA_NAVBAR)) {
        if (keep.has(id)) {
          continue;
        }
        if (id.endsWith("-browser-action")) {
          CUI.addWidgetToArea(id, CUI.AREA_ADDONS);
        } else {
          CUI.removeWidgetFromArea(id);
        }
        moved++;
      }
      Services.prefs.setIntPref("flow.toolbar.trimmed", TRIM_VERSION);
      this.log(`toolbar trimmed (${moved} items moved)`);
    } catch (e) {
      this.error("toolbar trim failed", e);
    }
  },

  /* ── Sidebery ──────────────────────────────────────────── */

  /* Sidebery settings that follow Flow options. Written only when they
   * differ; the first write keeps a backup (SideberyStore.restore). */
  sideberySettings() {
    const s = {};
    if (this.config.pinnedStyle !== "sidebery") {
      s.pinnedTabsList = this.config.pinnedStyle === "list";
    }
    return s;
  },

  async syncSidebery(attempt = 0) {
    if (!SideberyStore.running) {
      // Sidebery starts after the first window; try again shortly.
      if (attempt < 12) {
        lazy.setTimeout(() => this.syncSidebery(attempt + 1), 2500);
      }
      return;
    }
    try {
      const patch = this.sideberySettings();
      if (Object.keys(patch).length) {
        const r = await SideberyStore.apply(patch);
        if (Object.keys(r.written).length) {
          this.log(`Sidebery settings written: ${Object.keys(r.written).join(", ")}`);
        }
      }
    } catch (e) {
      this.error("writing Sidebery settings failed", e);
    }
  },

  registerActors() {
    try {
      ChromeUtils.registerWindowActor("FlowSidebery", {
        parent: { esModuleURI: "resource://flow/actors/FlowSideberyParent.sys.mjs" },
        child: {
          esModuleURI: "resource://flow/actors/FlowSideberyChild.sys.mjs",
          events: { DOMContentLoaded: {} },
        },
        remoteTypes: ["extension"],
        allFrames: true,
      });
    } catch (e) {
      this.error("registering the Sidebery actor failed", e);
    }
  },

  /* What the Sidebery sidebar of `win` should look like right now. */
  sideberyPayload(win) {
    const fw = win && this.windows.get(win);
    const c = this.config;
    return {
      enabled: c.sideberyInject,
      css: c.sideberyInject
        ? `${this.paletteText || ""}\n${this.sideberyCssText || ""}\n${c.sideberyCss || ""}`
        : "",
      attrs: {
        "flow-layout": fw ? fw.layout : "compact",
        "flow-density": c.density,
        "flow-material": c.material,
        "flow-motion": c.motion,
        "flow-rail": fw ? fw.railState : "wide",
        "flow-ctx": c.containerMark,
        "flow-guides": c.treeGuides,
        "flow-close": c.closeButton,
      },
      vars: {
        "--flow-rail": `${c.railWidth}px`,
        "--flow-sbw": `${c.sidebarWidth}px`,
        "--flow-indent": `${c.treeIndent}px`,
      },
    };
  },

  broadcastSidebery(win = null) {
    try {
      const { FlowSideberyParent } = ChromeUtils.importESModule(
        "resource://flow/actors/FlowSideberyParent.sys.mjs"
      );
      FlowSideberyParent.broadcast(win);
    } catch (e) {
      this.error("updating Sidebery failed", e);
    }
  },

  /* ── the Studio's API (through its experiment, results are JSON) ── */

  api: {
    status: () => FlowEngine.status(),
    set: partial => FlowEngine.set(partial),
    reset: keys => FlowEngine.reset(keys),
    setKeys: user => FlowEngine.setKeys(user),
    bindings: () => FlowEngine.bindings(),
    extensionCommands: () => FlowEngine.extensionCommands(),
    reloadStyles: () => FlowEngine.reloadStyles(),
    placementInfo: () => FlowPlacement.info(),
    setPlacement: map => FlowPlacement.set(map),
    sideberyRead: () => SideberyStore.read(),
    sideberyApply: patch => SideberyStore.apply(patch),
    sideberyRestore: () => SideberyStore.restore(),
    sideberyExport: (patch, name) => SideberyStore.exportImportFile(patch, name),
    sideberyProbe: async () => {
      const { FlowSideberyParent } = ChromeUtils.importESModule(
        "resource://flow/actors/FlowSideberyParent.sys.mjs"
      );
      return FlowSideberyParent.probe();
    },
    css: () => ({
      palette: FlowEngine.paletteText || "",
      sidebery: FlowEngine.sideberyCssText || "",
    }),
    /* Profiles from Nix (myconf.flowStudio). */
    studioPrefs: () => ({
      profiles: readJson(Services.prefs.getStringPref("flow.studio.profiles", ""), []),
      defaultProfile: Services.prefs.getStringPref("flow.studio.default", ""),
    }),
    log: () => FlowEngine.logBuffer.slice(-80),
  },

  /* ── diagnostics ───────────────────────────────────────── */

  log(msg) {
    this.logBuffer.push({ t: Date.now(), level: "info", msg });
    if (this.logBuffer.length > 120) {
      this.logBuffer.shift();
    }
    if (this.config.debug) {
      console.log(`Firefox Flow: ${msg}`);
    }
  },

  error(msg, e) {
    this.logBuffer.push({ t: Date.now(), level: "error", msg: e ? `${msg}: ${e}` : msg });
    if (this.logBuffer.length > 120) {
      this.logBuffer.shift();
    }
    console.error(`Firefox Flow: ${msg}`, e || "");
  },

  status() {
    const windows = [...this.windows.values()].map(fw => fw.describe());
    return {
      version: this.VERSION,
      schema: SCHEMA,
      actions: ACTIONS,
      config: { ...this.config },
      defaults: this.defaults(),
      overrides: this.overrides(),
      keys: { effective: this.keymap, defaults: this.keysDefault(), user: this.keysUser() },
      windows,
      styles: {
        ok: this.styles.ok,
        bytes: this.styles.css.length,
        files: this.styles.files,
        error: this.styles.error,
      },
      missingIds: this.missingIds || [],
      sidebery: {
        installed: !!SideberyStore.policy,
        running: SideberyStore.running,
        version: SideberyStore.version,
        managed: SideberyStore.managed(),
        hasBackup: SideberyStore.hasBackup,
      },
      toolbarTrimmed: Services.prefs.getIntPref("flow.toolbar.trimmed", 0) >= TRIM_VERSION,
      extensions: this.extensions.map(({ id, version }) => ({ id, version })),
      log: this.logBuffer.slice(-40),
    };
  },
};
