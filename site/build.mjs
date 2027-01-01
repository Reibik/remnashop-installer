import { landing, documentation, controls, features, featureGuide } from "./views.mjs";
import { copyFile, mkdir, readFile, writeFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import MarkdownIt from "markdown-it";
import { publishedReleases, repository } from "./releases.mjs";

const source = dirname(fileURLToPath(import.meta.url));
const root = dirname(source);
const dist = join(source, "dist");
const md = new MarkdownIt({ html: false, linkify: true });
const escape = md.utils.escapeHtml;
const read = (file) => readFile(join(root, file), "utf8");
const [readme, changelog] = await Promise.all([read("README.md"), read("CHANGELOG.md")]);
const releases =
  process.env.GITHUB_ACTIONS === "true"
    ? await publishedReleases({ token: process.env.GITHUB_TOKEN, signal: AbortSignal.timeout(8000) })
    : {};

const docs = [
  {
    slug: "overview/introduction",
    title: "Введение",
    description: "Что умеет Remnashop Installer и с чего начать.",
  },
  {
    slug: "getting-started",
    title: "Установка",
    description: "Подготовка сервера, подключение Remnawave и настройка HTTPS.",
  },
  {
    slug: "subscription-page",
    title: "Страница подписки",
    description: "Установка на отдельном домене, обновление и возврат предыдущей версии.",
  },
  {
    slug: "diagnostics",
    title: "Логи и диагностика",
    description: "Проверка сервисов, фильтрация ошибок и просмотр подробных записей.",
  },
  { slug: "maintenance", title: "Обслуживание", description: "Резервные копии и обновления." },
  { slug: "changelog", title: "История изменений", description: "Что изменилось в выпусках установщика." },
];

function readmeSection(title) {
  const lines = readme.split(/\r?\n/);
  const start = lines.indexOf(`## ${title}`);
  if (start < 0) throw new Error(`Раздел README не найден: ${title}`);
  const end = lines.findIndex((line, i) => i > start && line.startsWith("## "));
  return lines
    .slice(start + 1, end === -1 ? lines.length : end)
    .join("\n")
    .trim();
}

function markdown(content, base) {
  const toc = [];
  const counts = new Map();
  const tokens = md.parse(content, {});
  for (const [index, token] of tokens.entries()) {
    if (token.type === "heading_open") {
      const title = tokens[index + 1].children.map((child) => child.content).join("");
      const slug = title
        .toLowerCase()
        .replace(/[^\p{L}\p{N}]+/gu, "-")
        .replace(/^-|-$/g, "");
      const count = counts.get(slug) ?? 0;
      counts.set(slug, count + 1);
      const id = count ? `${slug}-${count + 1}` : slug;
      token.attrSet("id", id);
      toc.push({ id, title: escape(title), index });
    }
    for (const child of token.children ?? []) {
      if (child.type === "link_open") {
        const href = child.attrGet("href");
        if (href && !/^(?:[a-z][a-z0-9+.-]*:|[#/])/i.test(href)) {
          child.attrSet("href", `${repository}/blob/main/${href}`);
        }
      }
      if (child.type === "image" && child.attrGet("src")?.startsWith("docs/")) {
        child.attrSet("src", `${base}assets/${child.attrGet("src").split("/").at(-1)}`);
      }
    }
  }

  const sections = [...toc];
  if (toc[0]?.index !== 0) sections.unshift({ id: "overview", title: "", index: 0, lead: true });
  return sections.map(({ id, title, index, lead }, i) => {
    const part = tokens.slice(lead ? 0 : index + 3, sections[i + 1]?.index);
    const text = part
      .filter((t) => t.type === "inline" || t.type === "fence")
      .map((t) => t.content)
      .join(" ");
    return { id, title, text, body: md.renderer.render(part, md.options, {}) };
  });
}

const version = changelog.match(/^## (v\d+\.\d+\.\d+)\s*$/m)[1];
const commands = readmeSection("Быстрый старт")
  .match(/`{3}bash\s*([\s\S]*?)`{3}/)[1]
  .trim()
  .split("\n")
  .map(escape);
const searchIndex = [];
function shell({ title, description, base, current, page }) {
  return `<!doctype html>
<html lang="ru"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="description" content="${escape(description)}"><meta name="theme-color" content="#151b28">
<title>${escape(title)}</title>
<link rel="icon" href="${base}assets/icon.svg" type="image/svg+xml">
<link rel="preload" href="${base}assets/inter-cyrillic.woff2" as="font" type="font/woff2" crossorigin>
<link rel="stylesheet" href="${base}assets/site.css">
<script type="module" src="${base}assets/site.mjs"></script>
</head><body class="${current ? "reader" : "home"}" data-base="${base}">
<a class="skip" href="#content">Перейти к содержимому</a>
${page}
${controls()}
</body></html>`;
}

function releaseLink(channel, label) {
  const release =
    releases[channel] ??
    (channel === "stable" ? { tag: version, url: `${repository}/releases/tag/${version}` } : null);
  return `<a class="release" data-release="${channel}" href="${release?.url ?? repository + "/releases"}"><span>${label}</span><strong>${release?.tag ?? "GitHub Releases"}</strong></a>`;
}

const overview = `Установщик разворачивает Remnashop с Telegram-ботом и веб-кабинетом на Ubuntu 24.04 LTS. Он подготовит Docker Compose, подключит магазин к вашей панели Remnawave и настроит маршруты HTTPS.

Если магазин уже работает, мастер найдёт проект Docker Compose и предложит подключить недостающие сервисы. В том же меню можно проверить вебхуки, посмотреть логи и создать резервную копию.

## Возможности

${features.map(([, title, body]) => `- **${title}**. ${body}`).join("\n")}

## Как работает установщик

- На новом сервере мастер запросит домены магазина и кабинета, параметры Remnawave и способ подключения прокси.
- На сервере с Remnashop установщик обнаружит существующий проект и предложит добавить кабинет или обслуживать текущую установку.
- Операции выполняются в терминальном меню. Через него можно проверить состояние сервиса, открыть логи и сохранить резервную копию.

## Каналы установки

**Release** предназначен для стабильной установки. **Pre-release** даёт доступ к предварительным версиям из ветки \`dev\`. Канал можно сменить в пункте **9**. Для перехода с предварительной версии на стабильную выберите **9 → 2**.

## Управление меню

${readmeSection("Управление меню")}

## С чего начать

Подготовьте сервер Ubuntu, доступ sudo, работающую панель Remnawave и домены для магазина и кабинета. Для страницы подписки выделите ещё один домен. Откройте раздел «Установка» в меню документации, чтобы подключить панель и настроить HTTPS.`;

const docContent = [
  overview,
  readmeSection("Быстрый старт"),
  readmeSection("Страница подписки"),
  readmeSection("Логи и диагностика"),
  `## Как обновить установщик\n\n${readmeSection("Как обновить установщик")}\n\n## Операции в меню\n\n${readmeSection("Обслуживание")}\n\n## Проверки и область поддержки\n\n${readmeSection("Проверки и область поддержки")}`,
  changelog.replace(/^# [^\r\n]+\r?\n/, ""),
];

function docPage(current, index, base) {
  const sections = markdown(docContent[index], base);
  if (!sections[0].title)
    sections[0].title =
      ["Об установщике", "Перед установкой", "Страница подписки", "Диагностика"][index] || current.title;
  if (index === 0) {
    sections[0].body +=
      '<p>Начните с раздела <a href="' +
      base +
      'docs/getting-started/">«Установка»</a>. Если магазин уже работает, откройте <a href="' +
      base +
      'docs/maintenance/">«Обслуживание»</a>.</p>';
    sections.find((s) => s.title === "Возможности").body = featureGuide(base);
    sections.at(-1).body +=
      '<figure><img alt="Главное меню установщика" src="' +
      base +
      'assets/menu-preview.png" loading="lazy"></figure>';
  }
  if (index === 5)
    sections[0].body =
      '<div class="releases">' +
      releaseLink("stable", "Release") +
      releaseLink("preview", "Pre-release") +
      "</div>" +
      sections[0].body;
  for (const s of sections)
    searchIndex.push({ page: current.title, slug: current.slug, id: s.id, title: s.title, text: s.text });
  return documentation(docs, index, base, sections);
}

async function page(path, html) {
  const target = join(dist, path, "index.html");
  await mkdir(dirname(target), { recursive: true });
  await writeFile(target, html);
}

await page(
  "",
  shell({
    title: "Remnashop Installer",
    description: "Установка и обновление Remnashop, веб-кабинета и страницы подписки на Ubuntu.",
    base: "./",
    page: landing(version, releaseLink, commands),
  }),
);
await Promise.all(
  docs.map(async (doc, index) => {
    const base = "../".repeat(doc.slug.split("/").length + 1);
    await page(
      `docs/${doc.slug}`,
      shell({
        title: `${doc.title} — Remnashop Installer`,
        description: doc.description,
        base,
        current: doc.slug,
        page: docPage(doc, index, base),
      }),
    );
    await writeFile(
      join(dist, "docs", doc.slug, "index.md"),
      `# ${doc.title}\n\n${docContent[index]}\n`.replaceAll("](docs/", `](${base}assets/`),
    );
  }),
);
await page(
  "docs",
  '<!doctype html><html lang="ru"><meta charset="utf-8"><meta http-equiv="refresh" content="0;url=overview/introduction/"><title>Документация</title><a href="overview/introduction/">Документация</a></html>',
);
await mkdir(join(dist, "assets"), { recursive: true });
await Promise.all([
  writeFile(join(dist, "assets", "search.json"), JSON.stringify(searchIndex)),
  ...["latin", "cyrillic"].map((subset) =>
    copyFile(
      join(source, "node_modules/@fontsource-variable/inter/files", `inter-${subset}-wght-normal.woff2`),
      join(dist, "assets", `inter-${subset}.woff2`),
    ),
  ),
  ...["@fontsource-variable/inter", "lucide-static"].map((pkg) =>
    copyFile(
      join(source, "node_modules", pkg, "LICENSE"),
      join(dist, "assets", pkg.split("/").at(-1) + "-LICENSE.txt"),
    ),
  ),
  ...["site.css", "site.mjs", "releases.mjs", "icon.svg"].map((file) =>
    copyFile(join(source, file), join(dist, "assets", file)),
  ),
  ...["menu", "narrow", "action", "logs", "check"].map((name) =>
    copyFile(join(root, "docs", `${name}-preview.png`), join(dist, "assets", `${name}-preview.png`)),
  ),
]);
console.log("Site built in site/dist");
