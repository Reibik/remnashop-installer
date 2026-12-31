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
const releases = process.env.GITHUB_ACTIONS === "true"
  ? await publishedReleases({ token: process.env.GITHUB_TOKEN, signal: AbortSignal.timeout(8000) })
  : {};

const docs = [
  { slug: "overview/introduction", title: "Введение", description: "Что умеет Remnashop Installer и с чего начать." },
  { slug: "getting-started", title: "Установка", description: "Подготовка сервера, подключение Remnawave и настройка HTTPS." },
  { slug: "subscription-page", title: "Страница подписки", description: "Установка на отдельном домене, обновление и возврат предыдущей версии." },
  { slug: "diagnostics", title: "Логи и диагностика", description: "Проверка сервисов, фильтрация ошибок и просмотр подробных записей." },
  { slug: "maintenance", title: "Обслуживание", description: "Резервные копии и обновления." },
  { slug: "changelog", title: "История изменений", description: "Что изменилось в выпусках установщика." },
];

function readmeSection(title) {
  const lines = readme.split(/\r?\n/);
  const start = lines.indexOf(`## ${title}`);
  if (start < 0) throw new Error(`Раздел README не найден: ${title}`);
  const end = lines.findIndex((line, i) => i > start && line.startsWith("## "));
  return lines.slice(start + 1, end === -1 ? lines.length : end).join("\n").trim();
}

function markdown(content, base) {
  const toc = [];
  const counts = new Map();
  const tokens = md.parse(content, {});
  for (const [index, token] of tokens.entries()) {
    if (token.type === "heading_open") {
      const title = tokens[index + 1].children.map((child) => child.content).join("");
      const slug = title.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, "-").replace(/^-|-$/g, "");
      const count = counts.get(slug) ?? 0;
      counts.set(slug, count + 1);
      const id = count ? `${slug}-${count + 1}` : slug;
      token.attrSet("id", id);
      toc.push({ id, title });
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
  return { body: md.renderer.render(tokens, md.options, {}), toc };
}

function shell({ title, description, base, current, page }) {
  const docsActive = current ? ' aria-current="true"' : "";
  return `<!doctype html>
<html lang="ru"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="description" content="${escape(description)}"><meta name="theme-color" content="#111f25">
<title>${escape(title)}</title>
<link rel="icon" href="${base}assets/icon.svg" type="image/svg+xml">
<link rel="stylesheet" href="${base}assets/site.css">
<script type="module" src="${base}assets/site.mjs"></script>
</head><body>
<a class="skip" href="#content">Перейти к содержимому</a>
<header class="topbar"><nav class="frame topnav" aria-label="Основное меню">
  <a class="brand" href="${base}"><span class="mark" aria-hidden="true">&gt;_</span><span>Remnashop <strong>Installer</strong></span></a>
  <div class="top-links">
    <a href="${base}docs/overview/introduction/"${docsActive}>Документация</a>
    <a href="${repository}">GitHub</a>
  </div>
</nav></header>
${page}
<footer class="footer"><div class="frame"><span>Remnashop Installer</span><nav aria-label="Ссылки проекта"><a href="${repository}/releases">Релизы</a><a href="${repository}/issues">Сообщить о проблеме</a></nav></div></footer>
</body></html>`;
}

function releaseLink(channel, label) {
  const release = releases[channel];
  return `<a class="release" data-release="${channel}" href="${release?.url ?? repository + "/releases"}"><span>${label}</span><strong>${release?.tag ?? "GitHub Releases"}</strong></a>`;
}

function landing() {
  return `<main id="content">
  <section class="hero"><div class="frame hero-grid">
    <div class="hero-copy">
      <p class="label">Установщик для Ubuntu 24.04 LTS</p>
      <h1>Remnashop<br><em>Installer</em></h1>
      <p class="hero-description">Установите Telegram-бота, веб-кабинет и страницу подписки. Подключите Remnawave и управляйте обновлениями из одного меню.</p>
      <div class="actions"><a class="button primary" href="docs/getting-started/">Установить</a><a class="button secondary" href="docs/overview/introduction/">Документация</a></div>
    </div>
    <figure class="terminal">
      <figcaption>Меню установщика <span class="terminal-file">install.sh</span></figcaption>
      <img src="assets/menu-preview.png" alt="Меню Remnashop Installer с операциями управления и панелью версий">
      <div class="terminal-meta"><span>Установка и обслуживание</span><span>Docker Compose</span></div>
    </figure>
  </div><div class="frame release-line" aria-label="Выпуски установщика">
    ${releaseLink("stable", "Release")}${releaseLink("preview", "Pre-release")}
  </div></section>
  <section class="frame capabilities"><h2>От установки до обслуживания</h2>
    <div class="feature-list">
      <article><h3>Разверните магазин</h3><p>Установите Remnashop и кабинет или найдите уже работающие проекты Docker Compose.</p></article>
      <article><h3>Подключите панель и HTTPS</h3><p>Свяжите магазин с Remnawave. Выберите Caddy, Nginx с Certbot или свой прокси.</p></article>
      <article><h3>Управляйте из терминала</h3><p>Проверяйте сервисы, просматривайте <a href="docs/diagnostics/">журнал ошибок</a> и обновляйте <a href="docs/subscription-page/">страницу подписки</a>.</p></article>
    </div>
  </section>
  <section class="quickstart"><div class="frame quick-grid"><div><h2>Быстрый старт</h2><p>Запустите команды на сервере Ubuntu. При первом запуске выберите Release или Pre-release.</p><a class="text-link" href="docs/getting-started/">Требования и установка</a></div>
    <div class="code-shell"><pre data-copy><code>git clone ${repository}.git
cd remnashop-installer
sudo bash install.sh</code></pre></div>
  </div></section>
</main>`;
}

const overview = `Установщик разворачивает Remnashop с Telegram-ботом и веб-кабинетом на Ubuntu 24.04 LTS. Он подготовит Docker Compose, подключит магазин к вашей панели Remnawave и настроит маршруты HTTPS.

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
  const { body, toc } = markdown(docContent[index], base);
  const links = docs.map(({ slug, title }) => `<a href="${base}docs/${slug}/"${slug === current.slug ? ' aria-current="page"' : ""}>${title}</a>`).join("");
  const next = docs[index + 1];
  return `<main id="content" class="frame doc-grid">
    <aside class="doc-sidebar"><nav aria-label="Разделы документации"><p class="sidebar-title">Документация</p>${links}</nav></aside>
    <article class="article">
      <header class="article-header"><h1>${current.title}</h1><p>${current.description}</p></header>
      ${current.slug === "changelog" ? `<div class="docs-releases">${releaseLink("stable", "Release")}${releaseLink("preview", "Pre-release")}</div>` : ""}
      ${body}
      ${index === 0 ? '<figure class="doc-preview"><img src="' + base + 'assets/menu-preview.png" alt="Главное меню установщика"></figure>' : ""}
      ${next ? `<a class="next-page" href="${base}docs/${next.slug}/"><span>Следующий раздел</span><strong>${next.title}</strong></a>` : ""}
    </article>
    <aside class="outline"><nav aria-label="Оглавление"><p class="sidebar-title">На этой странице</p>${toc.map(({ id, title }) => `<a href="#${id}">${escape(title)}</a>`).join("")}</nav></aside>
  </main>`;
}

async function page(path, html) {
  const target = join(dist, path, "index.html");
  await mkdir(dirname(target), { recursive: true });
  await writeFile(target, html);
}

await page("", shell({
  title: "Remnashop Installer",
  description: "Установка и обновление Remnashop, веб-кабинета и страницы подписки на Ubuntu.",
  base: "./",
  page: landing(),
}));
await Promise.all(docs.map((doc, index) => {
  const base = "../".repeat(doc.slug.split("/").length + 1);
  return page(`docs/${doc.slug}`, shell({
    title: `${doc.title} — Remnashop Installer`,
    description: doc.description,
    base,
    current: doc.slug,
    page: docPage(doc, index, base),
  }));
}));
await page("docs", '<!doctype html><html lang="ru"><meta charset="utf-8"><meta http-equiv="refresh" content="0;url=overview/introduction/"><title>Документация</title><a href="overview/introduction/">Документация</a></html>');
await mkdir(join(dist, "assets"), { recursive: true });
await Promise.all([
  ...["site.css", "site.mjs", "releases.mjs", "icon.svg"].map((file) => copyFile(join(source, file), join(dist, "assets", file))),
  ...["menu", "narrow", "action", "logs", "check"].map((name) =>
    copyFile(join(root, "docs", `${name}-preview.png`), join(dist, "assets", `${name}-preview.png`))),
]);
console.log("Site built in site/dist");
