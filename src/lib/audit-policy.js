const defaults = { read: 30, delivery: 14, security: 90, care: 90, access: 180, oversight: 180 };

// Apply overrides only to new writes. Never change an existing receipt's expiry.
export function auditWindows(env = process.env) {
  const windows = { ...defaults };
  for (const category of Object.keys(defaults)) {
    const key = "AUDIT_" + category.toUpperCase() + "_DAYS";
    const value = env[key];
    if (value === undefined) continue;
    if (!/^[1-9][0-9]{0,3}$/.test(value) || Number(value) > 3650) {
      throw new Error(key + " must be an integer between 1 and 3650");
    }
    windows[category] = Number(value);
  }
  return Object.freeze(windows);
}
