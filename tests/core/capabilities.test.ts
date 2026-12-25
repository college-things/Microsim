// The desktop shell refuses any plugin command its capabilities file doesn't list, and only at run
// time: saving .ms14, PDF and ZIP files failed in the installed app while every browser check passed.
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const read = (path: string) => readFileSync(new URL(`../../${path}`, import.meta.url), "utf8");
const granted: string[] = JSON.parse(read("src-tauri/capabilities/default.json")).permissions;
const platform = read("src/ui/platform.ts");

/** Names destructured from a plugin's dynamic import in platform.ts. */
function used(plugin: string): string[] {
  return [...platform.matchAll(new RegExp(`const \\{([^}]*)\\} = await import\\("@tauri-apps/plugin-${plugin}"\\)`, "g"))]
    .flatMap((match) => match[1].split(",").map((name) => name.trim()));
}
const permission = (plugin: string, name: string) => `${plugin}:allow-${name.replace(/[A-Z]/g, (c) => `-${c.toLowerCase()}`)}`;

describe("desktop permissions", () => {
  it.each(["dialog", "fs"])("grants every %s command the app calls", (plugin) => {
    const names = used(plugin);
    expect(names.length).toBeGreaterThan(0);
    for (const name of names) expect(granted).toContain(permission(plugin, name));
  });

  it("covers both text and binary saves", () => {
    expect(used("fs")).toEqual(expect.arrayContaining(["readFile", "writeTextFile", "writeFile"]));
  });

  it("grants no file access beyond the files picked in a dialog", () => {
    expect(granted.filter((name) => /^fs:(scope|allow-(app|home|desktop|document|download)|default|read-all|write-all)/.test(name))).toEqual([]);
    expect(granted.every((name) => typeof name === "string")).toBe(true);
  });
});
