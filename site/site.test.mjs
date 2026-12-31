import { readFile, readdir, stat } from "node:fs/promises";
import { test } from "node:test";
import assert from "node:assert/strict";

const dist = new URL("./dist/", import.meta.url);
const paths = (await readdir(dist, { recursive: true })).filter((path) => path.endsWith("index.html"));
const publicRoot = new URL("https://reibik.github.io/remnashop-installer/");

test("the published home and introduction paths exist", async () => {
  for (const route of ["", "docs/overview/introduction/", "docs/getting-started/", "docs/subscription-page/", "docs/diagnostics/", "docs/maintenance/", "docs/changelog/"]) {
    const html = await readFile(new URL(`${route}index.html`, dist), "utf8");
    assert.match(html, /<html lang="ru">/);
    assert.match(html, /<h1(?: |>)/);
    if (route) assert.match(html, /aria-current="page"/);
  }
});

for (const path of paths) {
  const route = path.replaceAll("\\", "/").replace(/index\.html$/, "");
  test(`links and anchors on /${route}`, async () => {
    const html = await readFile(new URL(`${route}index.html`, dist), "utf8");
    const ids = [...html.matchAll(/\bid="([^"]+)"/g)].map((match) => match[1]);
    assert.equal(new Set(ids).size, ids.length, "Duplicate IDs");
    for (const [, href] of html.matchAll(/\b(?:src|href)="([^"]+)"/g)) {
      const target = new URL(href, new URL(route, publicRoot));
      if (target.origin !== publicRoot.origin) continue;
      assert.ok(target.href.startsWith(publicRoot.href), `Link leaves project path: ${href}`);
      const relative = target.pathname.slice(publicRoot.pathname.length);
      const file = relative === "" || relative.endsWith("/") ? `${relative}index.html` : relative;
      assert.ok((await stat(new URL(file, dist))).isFile(), href);
      if (href.startsWith("#")) assert.ok(ids.includes(decodeURIComponent(target.hash.slice(1))), href);
    }
  });
}

test("introduction shows navigation, compact layout and monochrome mode", async () => {
  const overview = await readFile(new URL("docs/overview/introduction/index.html", dist), "utf8");
  for (const text of ["↑", "↓", "Enter", "narrow-preview.png", "NO_COLOR=1"]) assert.ok(overview.includes(text));
});

test("diagnostics documents both previews, keyboard controls and privacy", async () => {
  const page = await readFile(new URL("docs/diagnostics/index.html", dist), "utf8");
  for (const text of ["logs-preview.png", "check-preview.png", "--preview logs", "--preview check",
    "<strong>E</strong>", "<strong>D</strong>", "IP-адреса"]) assert.ok(page.includes(text), text);
});

test("stable install command and upgrade instructions match install.sh", async () => {
  const script = await readFile(new URL("../install.sh", import.meta.url), "utf8");
  const current = script.match(/^VERSION=(\S+)$/m)?.[1];
  assert.ok(current);
  const changelog = await readFile(new URL("../CHANGELOG.md", import.meta.url), "utf8");
  const version = current.includes("-") ? changelog.match(/^## v(\d+\.\d+\.\d+)\s*$/m)?.[1] : current;
  assert.ok(version);
  const start = await readFile(new URL("docs/getting-started/index.html", dist), "utf8");
  assert.ok(start.includes(`release=v${version}`));
  const maintenance = await readFile(new URL("docs/maintenance/index.html", dist), "utf8");
  for (const text of ["9 → 1", "9 → 2", version]) assert.ok(maintenance.includes(text));
  const page = await readFile(new URL("docs/subscription-page/index.html", dist), "utf8");
  for (const text of ["U → 3", "S → 2", "APP_ORIGINS", "action-preview.png"]) assert.ok(page.includes(text));
  assert.doesNotMatch(page, /data-release=/);
  const log = await readFile(new URL("docs/changelog/index.html", dist), "utf8");
  assert.match(log, /data-release="stable"/);
  assert.ok(log.includes(`v${version}`));
  assert.ok(log.includes(`v${current}`));
});
