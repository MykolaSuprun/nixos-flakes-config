/* Firefox Flow — Sidebery's settings.
 *
 * Sidebery has no API for other add-ons and reads its settings only when it
 * starts. Flow (its one-time baseline) and Flow Studio therefore write the
 * "settings" object in Sidebery's
 * storage.local (the IndexedDB backend, or the older JSON file) and reloads
 * the add-on. Keys forced through managed storage (the Nix policy) are left
 * alone: Sidebery would ignore them anyway.
 *
 * The first write keeps a backup of the previous settings in a pref, so
 * restore() can put them back. */

const lazy = {};
ChromeUtils.defineESModuleGetters(lazy, {
  AddonManager: "resource://gre/modules/AddonManager.sys.mjs",
  Downloads: "resource://gre/modules/Downloads.sys.mjs",
  ExtensionStorage: "resource://gre/modules/ExtensionStorage.sys.mjs",
  ExtensionStorageIDB: "resource://gre/modules/ExtensionStorageIDB.sys.mjs",
});

export const SIDEBERY_ID = "{3c078156-979c-498b-8990-85f7987dd929}";
const BACKUP_PREF = "flow.sidebery.backup";

export const SideberyStore = {
  get policy() {
    return WebExtensionPolicy.getByID(SIDEBERY_ID) ?? null;
  },

  get running() {
    return !!this.policy?.extension;
  },

  get version() {
    return this.policy?.extension?.version ?? null;
  },

  /* Settings the Nix policy forces (they win over local settings). */
  managed() {
    try {
      return Services.policies.getExtensionPolicy(SIDEBERY_ID)?.settings ?? {};
    } catch (e) {
      return {};
    }
  },

  get hasBackup() {
    return Services.prefs.prefHasUserValue(BACKUP_PREF);
  },

  async backend() {
    const ext = this.policy?.extension;
    if (!ext) {
      throw new Error("Sidebery is not installed or not running");
    }
    const IDB = lazy.ExtensionStorageIDB;
    if (IDB.isBackendEnabled && IDB.isMigratedExtension(ext)) {
      const db = await IDB.open(
        IDB.getStoragePrincipal(ext),
        ext.hasPermission("unlimitedStorage")
      );
      return { kind: "indexeddb", get: keys => db.get(keys), set: items => db.set(items) };
    }
    // The JSON backend hands out StructuredCloneHolders; spreading one
    // yields {}, which would write back an empty settings object.
    return {
      kind: "json",
      get: async keys => {
        const out = await lazy.ExtensionStorage.get(ext.id, keys);
        for (const [k, v] of Object.entries(out)) {
          if (v instanceof StructuredCloneHolder) {
            out[k] = v.deserialize(globalThis);
          }
        }
        return out;
      },
      set: items => lazy.ExtensionStorage.set(ext.id, items),
    };
  },

  async read() {
    const store = await this.backend();
    const { settings } = await store.get(["settings"]);
    return settings ?? {};
  },

  /* Merge `patch` into Sidebery's settings and reload it. Returns what was
   * written and what was skipped because the policy manages it. */
  async apply(patch) {
    const managed = this.managed();
    const store = await this.backend();
    const { settings = {} } = await store.get(["settings"]);
    if (typeof settings !== "object" || settings === null || Array.isArray(settings)) {
      throw new Error("Sidebery's settings could not be read; nothing was written");
    }
    if (!this.hasBackup) {
      Services.prefs.setStringPref(BACKUP_PREF, JSON.stringify(settings));
    }
    const written = {};
    const skipped = [];
    for (const [key, value] of Object.entries(patch || {})) {
      if (key in managed) {
        skipped.push(key);
      } else if (settings[key] !== value) {
        written[key] = value;
      }
    }
    if (Object.keys(written).length) {
      await store.set({ settings: { ...settings, ...written } });
      await this.reload();
    }
    return { written, skipped, backend: store.kind };
  },

  /* Put back the settings from before the first write. */
  async restore() {
    const json = Services.prefs.getStringPref(BACKUP_PREF, "");
    if (!json) {
      return false;
    }
    const store = await this.backend();
    await store.set({ settings: JSON.parse(json) });
    Services.prefs.clearUserPref(BACKUP_PREF);
    await this.reload();
    return true;
  },

  async reload() {
    const addon = await lazy.AddonManager.getAddonByID(SIDEBERY_ID);
    await addon?.reload();
  },

  /* A file for Sidebery's Settings → Help → Import addon data: the current
   * settings with the profile's on top. */
  async exportImportFile(patch, name) {
    let current = {};
    try {
      current = await this.read();
    } catch (e) {}
    const data = {
      settings: { ...current, ...patch },
      ver: this.version ?? "5.0.0",
    };
    const dir = await lazy.Downloads.getPreferredDownloadsDirectory();
    const slug = String(name || "profile")
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, "-")
      .replace(/^-|-$/g, "");
    const path = PathUtils.join(dir, `sidebery-flow-${slug || "profile"}.json`);
    await IOUtils.writeJSON(path, data, { tmpPath: `${path}.tmp` });
    return path;
  },
};
