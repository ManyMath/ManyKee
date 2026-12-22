// Build the example vault shown in the ManyKee.com screenshots.
//
// The vault is written with ManyKee's own KeePassXC WebAssembly package (the
// same module the browser worker loads), so no native build is needed and the
// file is a normal KDBX 4 database. All content is invented. Entry passwords
// and the one-time code secret are random and never printed, so every run
// writes a different file with the same groups and entries.
//
// It writes <out-dir>/Personal.kdbx, the vault every screenshot opens.
//
// Prerequisites
//   - Node 20 or newer.
//   - A wasm-pack `--target web` build of rust/keepassxc-wasm (the files
//     keepassxc_wasm.js and keepassxc_wasm_bg.wasm). tool/build_web.sh leaves
//     one in apps/ManyKee.com/build/dist/web/pkg, which is the default.
//
// Usage, from anywhere
//   node apps/ManyKee.com/tool/make_showcase_vault.mjs [wasm-pkg-dir] [out-dir] [master-password]
//
// Defaults
//   wasm-pkg-dir     apps/ManyKee.com/build/dist/web/pkg
//   out-dir          apps/ManyKee.com/build/showcase (build/ is ignored by git)
//   master-password  showcase-demo-passphrase (tool/capture_showcase.sh uses the same default)
import { randomBytes } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const siteAppDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const [
  pkgDir = path.join(siteAppDir, "build", "dist", "web", "pkg"),
  outDir = path.join(siteAppDir, "build", "showcase"),
  masterPassword = "showcase-demo-passphrase",
] = process.argv.slice(2);

if (!existsSync(path.resolve(pkgDir, "keepassxc_wasm.js"))) {
  console.error(
    `no keepassxc_wasm.js in ${pkgDir}\n` +
      "Build the site first (apps/ManyKee.com/tool/build_web.sh) or pass a wasm-pack output directory.\n" +
      "usage: node make_showcase_vault.mjs [wasm-pkg-dir] [out-dir] [master-password]",
  );
  process.exit(2);
}

const wasm = await import(
  pathToFileURL(path.resolve(pkgDir, "keepassxc_wasm.js")).href
);
wasm.initSync({
  module: readFileSync(path.resolve(pkgDir, "keepassxc_wasm_bg.wasm")),
});

const USER = "robin.ellis";
const MAIL = `${USER}@example.com`;

// [group, [entries]] or [group, [entries], [[subgroup, [entries]]]].
// An entry is [title, username, url, notes].
const VAULT = [
  [
    "Personal",
    [
      ["Cloud Storage", MAIL, "https://drive.example.com", ""],
      ["Electric Utility", "robin.ellis", "https://power.example.com", ""],
      [
        "Email",
        MAIL,
        "https://mail.example.com",
        "Recovery codes are printed and kept in the blue folder.\n" +
          "Two-step sign-in uses the authenticator app on the phone.",
      ],
      ["Gym Membership", MAIL, "https://members.example.com", ""],
      ["Health Portal", "robin.ellis", "https://patients.example.org", ""],
      ["Home Router", "admin", "http://192.168.1.1", "Label with the Wi-Fi name is under the router."],
      ["Library Card", "20417-338", "https://library.example.org", ""],
      ["Phone Carrier", MAIL, "https://account.example.net", ""],
      ["Photo Prints", MAIL, "https://prints.example.com", ""],
      ["Streaming", MAIL, "https://watch.example.com", "Family plan, renews in March."],
    ],
  ],
  [
    "Work",
    [
      ["Company Sign-in", "rellis", "https://sso.example.com", ""],
      ["Issue Tracker", "rellis", "https://issues.example.com", ""],
      ["Payroll", "rellis", "https://payroll.example.com", ""],
      ["VPN", "rellis", "", ""],
    ],
    [
      [
        "Client Portals",
        [
          ["Harbor Street Bakery", "robin@example.com", "https://portal.example.net/harbor", ""],
          ["Juniper Dental", "robin@example.com", "https://portal.example.net/juniper", ""],
        ],
      ],
    ],
  ],
  [
    "Banking",
    [
      ["Checking Account", "robin.ellis", "https://bank.example.com", ""],
      ["Credit Card", "robin.ellis", "https://cards.example.com", ""],
      ["Savings", "robin.ellis", "https://bank.example.com", ""],
      [
        "Tax Portal",
        MAIL,
        "https://tax.example.org",
        "Filed online in April. The confirmation letter is attached.",
      ],
    ],
  ],
  [
    "Shopping",
    [
      ["Bookshop", MAIL, "https://books.example.com", ""],
      ["Grocery Delivery", MAIL, "https://groceries.example.com", ""],
      ["Hardware Store", MAIL, "https://tools.example.com", ""],
    ],
  ],
  [
    "Travel",
    [
      ["Airline Rewards", MAIL, "https://fly.example.com", ""],
      ["Hotel Loyalty", MAIL, "https://stay.example.com", ""],
      ["Rail Pass", MAIL, "https://rail.example.com", ""],
    ],
  ],
];

const BASE32 = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
const randomBase32 = (length) =>
  Array.from(randomBytes(length), (byte) => BASE32[byte % 32]).join("");

// Extra fields, keyed by entry title: [name, value, protected].
const EXTRA_FIELDS = {
  Email: [
    // KeePassXC keeps one-time code settings in the otp field.
    [
      "otp",
      `otpauth://totp/Example%20Mail:${encodeURIComponent(MAIL)}` +
        `?secret=${randomBase32(32)}&period=30&digits=6&issuer=Example%20Mail`,
      true,
    ],
  ],
  "Home Router": [
    ["Wi-Fi name", "Ellis-Home-5G", false],
    ["Wi-Fi password", randomBytes(12).toString("base64url"), true],
    ["Admin PIN", String(100000 + (randomBytes(3).readUIntBE(0, 3) % 900000)), true],
  ],
};

// Attachments and expiry dates, keyed by entry title.
const ATTACHMENTS = {
  "Tax Portal": [
    ["confirmation-letter.txt", "Return received. Reference TX-2026-0418-7731.\n"],
    ["checklist.txt", "W-2\n1099-INT\nReceipts for donations\n"],
  ],
};
const EXPIRES = { "Tax Portal": "2027-04-15T12:00:00Z" };

const { handle } = JSON.parse(wasm.create_db());

function addEntries(groupUuid, entries) {
  for (const [title, username, url, notes] of entries) {
    const entry = JSON.parse(wasm.create_entry(handle, groupUuid, title));
    const set = (name, value, isProtected = false) =>
      wasm.set_entry_field(handle, entry.uuid, name, value, isProtected);
    set("UserName", username);
    set("Password", randomBytes(15).toString("base64url"), true);
    if (url) set("URL", url);
    if (notes) set("Notes", notes);
    for (const [name, value, isProtected] of EXTRA_FIELDS[title] ?? []) {
      set(name, value, isProtected);
    }
    for (const [name, text] of ATTACHMENTS[title] ?? []) {
      wasm.set_attachment(handle, entry.uuid, name, new TextEncoder().encode(text));
    }
    if (EXPIRES[title]) {
      wasm.apply_entry_changes(
        handle,
        entry.uuid,
        JSON.stringify([{ op: "set_expiry", expires: EXPIRES[title] }]),
      );
    }
  }
}

let entryCount = 0;
for (const [name, entries, subgroups = []] of VAULT) {
  const group = JSON.parse(wasm.create_group(handle, "", name));
  addEntries(group.uuid, entries);
  entryCount += entries.length;
  for (const [subName, subEntries] of subgroups) {
    const sub = JSON.parse(wasm.create_group(handle, group.uuid, subName));
    addEntries(sub.uuid, subEntries);
    entryCount += subEntries.length;
  }
}

const bytes = Buffer.from(wasm.save_db(handle, masterPassword), "hex");
wasm.close_db(handle);
mkdirSync(path.resolve(outDir), { recursive: true });
const personal = path.join(outDir, "Personal.kdbx");
writeFileSync(personal, bytes);
console.log(`wrote ${personal}: ${VAULT.length} top-level groups, ${entryCount} entries, ${bytes.length} bytes`);

