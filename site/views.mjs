import { readFileSync } from "node:fs";
import { repository } from "./releases.mjs";

const symbols = new Map();
export function icon(name) {
  if (!symbols.has(name)) {
    const svg = readFileSync(
      new URL(`./node_modules/lucide-static/icons/${name}.svg`, import.meta.url),
      "utf8",
    );
    symbols.set(name, svg.slice(svg.indexOf(">", svg.indexOf("<svg")) + 1, svg.indexOf("</svg>")).trim());
  }
  return `<svg class="icon" aria-hidden="true" viewBox="0 0 24 24">${symbols.get(name)}</svg>`;
}
const circle = (name) => `<span class="circle">${icon(name)}</span>`;
const github = `<svg class="social" aria-hidden="true" viewBox="0 0 24 24"><path d="M12 .5a12 12 0 0 0-3.8 23.38c.6.1.82-.26.82-.58v-2.24c-3.34.72-4.04-1.42-4.04-1.42-.54-1.4-1.33-1.77-1.33-1.77-1.09-.74.08-.73.08-.73 1.21.09 1.84 1.24 1.84 1.24 1.07 1.84 2.8 1.31 3.49 1 .11-.78.42-1.31.76-1.61-2.67-.3-5.47-1.33-5.47-5.93 0-1.31.47-2.38 1.23-3.22-.12-.3-.53-1.53.12-3.18 0 0 1-.32 3.3 1.23a11.5 11.5 0 0 1 6 0c2.29-1.55 3.29-1.23 3.29-1.23.65 1.65.24 2.88.12 3.18.77.84 1.23 1.91 1.23 3.22 0 4.61-2.81 5.63-5.48 5.92.43.37.82 1.11.82 2.24v3.3c0 .32.22.69.83.57A12 12 0 0 0 12 .5"/></svg>`;
const plane = `<svg class="social" aria-hidden="true" viewBox="0 0 24 24"><path d="M2 11 21 3q2-.9 1.6 1.3l-3.3 15.6q-.4 1.7-2 .8l-5.4-4-2.7 2.6q-.5.5-.9.4l.4-5.5L18 6.5 6.5 13.3l-4.4-1.4q-1-.3-.1-.9"/></svg>`;
const telegram = "https://t.me/remna_shop";
const brand = (base, docs = false) =>
  `<a class="brand" href="${base}"><img width="28" height="32" src="${base}assets/icon.svg" alt=""><span>Remnashop Installer${docs ? "<small>Документация</small>" : ""}</span></a>`;
const search = `<button type="button" class="find pill" aria-label="Поиск" aria-haspopup="dialog">${icon("search")}<span>Поиск</span></button>`;
const social = `<a href="${repository}">${github}GitHub</a><a href="${telegram}" title="Канал Remnashop">${plane}Telegram</a>`;
export function controls() {
  return `<button class="motion pill" aria-label="Анимация фона" aria-pressed="false">${icon("zap")}</button>
  <dialog id="search" aria-label="Поиск по документации">
    <form method="dialog" class="panel">${icon("search")}<input type="search" aria-label="Поиск по документации" placeholder="Поиск" autofocus><button class="pill" aria-label="Закрыть">ESC</button></form>
    <div class="results" aria-live="polite"></div>
  </dialog>
  <dialog id="zoom" aria-label="Снимок установщика"><form method="dialog"><button class="pill" aria-label="Закрыть">${icon("x")}</button></form><img alt=""></dialog>`;
}
export const features = [
  [
    "bot",
    "Магазин и Telegram-бот",
    "Мастер проверит сервер, подготовит Docker Compose и запустит Remnashop.",
    "getting-started",
  ],
  [
    "laptop",
    "Веб-кабинет",
    "Подключите кабинет к действующему магазину или разверните оба сервиса за один запуск.",
    "getting-started",
  ],
  [
    "smartphone",
    "Страница подписки",
    "Установите страницу на отдельном домене. Обновляйте её и возвращайтесь к предыдущей версии из меню.",
    "subscription-page",
  ],
  [
    "network",
    "Подключение Remnawave",
    "Свяжите магазин с панелью на том же сервере или на другом VPS. Проверьте вебхуки после настройки.",
    "getting-started",
  ],
  [
    "shield-check",
    "Прокси и HTTPS",
    "Выберите Caddy, Nginx с Certbot или оставьте свой прокси. Мастер проверит DNS и порты.",
    "getting-started",
  ],
  [
    "activity",
    "Проверка сервисов",
    "Проверьте контейнеры, сертификаты и вебхук Telegram. Все результаты появятся в одном окне.",
    "diagnostics",
  ],
  [
    "scroll-text",
    "Журнал событий",
    "Отфильтруйте предупреждения и ошибки клавишей E. Откройте подробности записи клавишей D.",
    "diagnostics",
  ],
  [
    "archive",
    "Резервные копии",
    "Сохраните данные и настройки перед обслуживанием. Инструкции по восстановлению есть в документации.",
    "maintenance",
  ],
  [
    "refresh-cw",
    "Обновления",
    "Сравните установленные версии с новыми выпусками. Обновите отдельный компонент или смените канал установщика.",
    "maintenance",
  ],
];
const screens = [
  ["layout-grid", "Обзор"],
  ["terminal", "Главное меню", "menu"],
  ["smartphone", "Подписка", "action"],
  ["activity", "Диагностика", "check"],
  ["scroll-text", "Журнал событий", "logs"],
];
function demo(version) {
  const tiles = [
    ["bot", "Remnashop", "v1.3.1", "Установлен"],
    ["laptop", "Кабинет", "v1.3.1", "Подключён"],
    ["smartphone", "Подписка", "v1.1.0", "Доступна v1.1.1"],
    ["terminal", "Установщик", version, "Канал Release"],
  ];
  return `<section class="demo frame" aria-label="Демонстрация установщика">
  <div class="tabs pill" role="tablist" aria-label="Экраны установщика">${screens.map(([, title], i) => `<button role="tab" id="tab-${i}" aria-selected="${!i}" aria-controls="view-${i}" tabindex="${i ? -1 : 0}">${title}</button>`).join("")}</div>
  <div class="stage">
    <div class="rail"><img src="assets/icon.svg" width="28" height="32" alt="">${screens.map(([glyph, title], i) => `<button aria-label="${title}" title="${title}" data-index="${i}" aria-pressed="${!i}">${icon(glyph)}</button>`).join("")}</div>
    <div class="panel dashboard">
      ${screens
        .map(
          (
            [glyph, title, shot],
            i,
          ) => `<div role="tabpanel" id="view-${i}" aria-labelledby="tab-${i}" ${i ? "hidden" : ""}>
      <div class="toolbar glass">${circle(glyph)}<h2>${title}</h2><small>Демо</small><span class="spacer"></span>${icon("terminal")}<span>install.sh</span></div>
      ${i ? "" : `<div class="tiles">${tiles.map(([glyph, label, value, note], n) => `<div class="card tile"><div>${circle(glyph)}${label}</div><b>${value}</b><small class="${n === 2 ? "warn" : ""}">${note}</small></div>`).join("")}</div>`}
      <figure class="screen"><img src="assets/${shot || "menu"}-preview.png" alt="${title} · демонстрационный экран Remnashop Installer" ${i ? 'loading="lazy"' : ""}></figure></div>`,
        )
        .join("")}
    </div>
  </div></section>`;
}
export function landing(version, releaseLink, commands) {
  const links = `<a href="docs/overview/introduction/">Документация</a><a href="docs/changelog/">Релизы</a>`;
  const steps = [
    [
      "Скачайте установщик",
      commands.slice(0, 2).join("\n"),
      "На сервере с Ubuntu 24.04 LTS понадобятся git, curl и python3.",
    ],
    [
      "Проверьте сервер",
      "bash install.sh --check",
      "Проверка покажет состояние сервера и не изменит настройки.",
    ],
    [
      "Запустите мастер",
      commands[2],
      "Выберите канал Release или Pre-release. Для новой установки откройте пункт 1 и следуйте подсказкам.",
    ],
  ];
  return `<header class="top glass"><nav aria-label="Основное меню">
    ${brand("./")}<div class="navlinks">${links}</div><span class="spacer"></span>${search}
    <a class="version pill" aria-label="История версий" href="docs/changelog/">${icon("tags")}${version}</a>
    <a class="net" href="${repository}" aria-label="GitHub">${github}<span id="stars"></span></a>
    <a class="net" href="${telegram}" aria-label="Telegram Remnashop" title="Telegram Remnashop">${plane}</a>
    <button class="menu" aria-label="Меню" aria-expanded="false" aria-controls="mobile-menu">${icon("chevron-down")}</button>
    <div class="panel" id="mobile-menu" hidden>${links}${social}</div>
  </nav></header>
  <main id="content">
    <section class="hero frame">
      <div class="badge pill">Бесплатно · Открытый код · Ubuntu 24.04</div>
      <h1>Установка Remnashop<br> на вашем сервере</h1>
      <p>Разверните Telegram‑бота, веб‑кабинет и страницу подписки на Ubuntu.<br> Подключите Remnawave, настройте HTTPS и обновляйте сервисы из одного меню.</p>
      <div class="actions"><a class="primary" href="docs/overview/introduction/">${icon("book-open")}Документация${icon("arrow-right")}</a>${social}</div>
    </section>
    ${demo(version)}
    <section class="frame panel features">
      <div class="toolbar glass">${circle("layers")}<h2>Возможности установщика</h2><a href="docs/overview/introduction/">Все возможности ${icon("arrow-right")}</a></div>
      <div class="feature-list">${features.map(([symbol, title, body, path]) => `<a class="card" href="docs/${path}/"><h3>${circle(symbol)}${title}</h3><p>${body}</p></a>`).join("")}</div>
    </section>
    <section class="frame quick" id="start"><h2>Быстрый старт</h2><p>Три шага до запуска установщика на сервере.</p>
      <ol>${steps.map(([title, code, info]) => `<li class="card"><h3>${title}</h3><pre data-copy><code>${code}</code></pre><p>${info}</p></li>`).join("")}</ol>
      <a class="cta" href="docs/getting-started/">Полная инструкция по установке ${icon("arrow-right")}</a>
    </section>
  </main>
  <footer class="frame">${brand("./")}<div class="releases">${releaseLink("stable", "Release")}${releaseLink("preview", "Pre-release")}</div><a href="${repository}/issues">Сообщить о проблеме ${icon("arrow-up-right")}</a></footer>`;
}

export function featureGuide(base) {
  return features
    .map(
      ([symbol, title, body, path]) =>
        `<details class="guide"><summary>${circle(symbol)}${title}${icon("chevron-down")}</summary><p>${body} <a href="${base}docs/${path}/">Подробнее →</a></p></details>`,
    )
    .join("");
}
export function documentation(docs, index, base, sections) {
  const current = docs[index];
  const glyphs = ["book-open", "download", "smartphone", "activity", "settings-2", "history"];
  const dest = (i) => `${base}docs/${docs[i].slug}/`;
  const toggle = `<button class="toggle" aria-label="Разделы документации" aria-controls="sections" aria-expanded="true">${icon("panel-left")}</button>`;
  const groups = [
    ["Обзор", [0, 5]],
    ["Начало", [1, 2]],
    ["Управление", [3, 4]],
  ];
  const jump = (i) =>
    docs[i]
      ? `<a class="pill" href="${dest(i)}">${i < index ? icon("arrow-left") : ""}${docs[i].title}${i > index ? icon("arrow-right") : ""}</a>`
      : "";
  return `<div class="docs">
    <header class="doc-mobile glass">${brand(base, true)}${search}${toggle}</header>
    <aside id="sections">
      <div class="sidehead">${brand(base, true)}${toggle}</div>
      <nav aria-label="Разделы документации">${groups
        .map(
          ([group, ids]) => `<details open>
        <summary>${group}${icon("chevron-down")}</summary><div>${ids.map((i) => `<a href="${dest(i)}"${i === index ? ' aria-current="page"' : ""}>${icon(glyphs[i])}${docs[i].title}</a>`).join("")}</div>
      </details>`,
        )
        .join("")}</nav>
      <div class="sidefoot">${social}<a class="pill" href="${base}">${icon("arrow-left")}На главную</a></div>
    </aside>
    <main id="content">
      <div class="crumb"><div class="reopen">${toggle}</div>
        <details class="toc"><summary class="pill"><span class="progress"></span><span id="active-title">${sections[0].title}</span>${icon("chevron-down")}</summary>
          <nav class="panel" aria-label="Оглавление">${sections.map((s) => `<a href="#${s.id}">${s.title}</a>`).join("")}</nav>
        </details>
      </div>
      <article class="panel">
        <header class="toolbar glass">${circle(glyphs[index])}<h1>${current.title}</h1>${search}
        <button class="pill markdown">${icon("copy")}<span>Скопировать Markdown</span></button>
        <details class="open"><summary class="pill">Открыть ${icon("chevron-down")}</summary>
          <div class="panel"><a href="index.md">Markdown ${icon("file-text")}</a><a href="${repository}/blob/main/${index === 5 ? "CHANGELOG.md" : index === 0 ? "site/build.mjs" : "README.md"}">GitHub ${github}</a></div>
        </details></header>
        ${sections
          .map(
            (
              { id, title, body },
              i,
            ) => `<section class="card block" id="${id}"><header>${circle(i ? "layers" : "info")}<div><h2><a href="#${id}">${title}</a></h2>${i ? (title === "Возможности" ? "<small>Что умеет установщик</small>" : "") : `<small>${current.description}</small>`}</div></header>
          <div class="prose">${body}</div></section>`,
          )
          .join("")}
        <nav class="pager" aria-label="Соседние разделы">${jump(index - 1)}<span class="spacer"></span>${jump(index + 1)}</nav>
      </article>
    </main>
  </div>`;
}
