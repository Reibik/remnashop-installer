import { publishedReleases } from "./releases.mjs";

const $ = (s) => document.querySelector(s);
const all = (s) => Array.from(document.querySelectorAll(s));
const body = document.body;
const base = body.dataset.base;
const mobile = matchMedia("(max-width:900px)");
const motion = $(".motion");
function animate(enabled) {
  body.classList.toggle("moving", enabled);
  motion.setAttribute("aria-pressed", enabled);
  motion.title = enabled ? "Выключить анимацию фона" : "Включить анимацию фона";
}
let preference;
try {
  preference = localStorage.getItem("installer.motion");
} catch {}
animate(preference ? preference === "on" : !matchMedia("(prefers-reduced-motion: reduce)").matches);
motion.onclick = () => {
  animate(!body.classList.contains("moving"));
  try {
    localStorage.setItem("installer.motion", body.classList.contains("moving") ? "on" : "off");
  } catch {}
};

const menu = $(".menu");
const sections = $("#sections");
const toggles = all(".toggle");
function navState() {
  for (const btn of toggles)
    btn.setAttribute(
      "aria-expanded",
      mobile.matches ? body.classList.contains("drawer") : !body.classList.contains("collapsed"),
    );
}
function closeMenus() {
  if (menu) {
    $("#mobile-menu").hidden = true;
    menu.setAttribute("aria-expanded", "false");
  }
  body.classList.remove("drawer");
  all(".open,.toc").forEach((d) => (d.open = false));
  navState();
}
if (menu)
  menu.onclick = () => {
    const panel = $("#mobile-menu");
    panel.hidden = !panel.hidden;
    menu.setAttribute("aria-expanded", !panel.hidden);
  };
for (const btn of toggles)
  btn.onclick = () => {
    body.classList.toggle(mobile.matches ? "drawer" : "collapsed");
    navState();
  };
mobile.addEventListener("change", closeMenus);
navState();
document.addEventListener("click", (event) => {
  const el = event.target;
  if (!el.closest(".menu,.toggle,#sections,.toc,.open") || el.closest("a")) closeMenus();
  for (const d of all(".open,.toc")) if (!d.contains(el)) d.open = false;
});
const blocks = all(".block");
function scrollPosition() {
  body.classList.toggle("scrolled", window.scrollY > 80);
  if (!sections) return;
  const max = document.documentElement.scrollHeight - innerHeight;
  const read = max > 0 ? Math.min(1, Math.max(0, scrollY / max)) : 0;
  const top = mobile.matches ? 150 : 95;
  const active =
    read === 1 ? blocks.at(-1) : blocks.findLast((b) => b.getBoundingClientRect().top <= top) || blocks[0];
  const title = active.querySelector("h2").textContent;
  if ($("#active-title").textContent !== title) $("#active-title").textContent = title;
  $(".progress").style.setProperty("--read", read * 100 + "%");
}
scrollPosition();
window.addEventListener("scroll", scrollPosition, { passive: true });
window.addEventListener("resize", scrollPosition);

const tabs = all(".tabs button");
const rail = all(".rail button");
function selectTab(i, focus) {
  tabs.forEach((tab, k) => {
    tab.setAttribute("aria-selected", i === k);
    tab.tabIndex = i === k ? 0 : -1;
    rail[k].setAttribute("aria-pressed", i === k);
    document.getElementById(tab.getAttribute("aria-controls")).hidden = i !== k;
  });
  if (focus) tabs[i].focus({ preventScroll: true });
  const bar = $(".tabs");
  bar.scrollLeft +=
    tabs[i].getBoundingClientRect().left -
    bar.getBoundingClientRect().left +
    (tabs[i].offsetWidth - bar.clientWidth) / 2;
}
tabs.forEach((tab, i) => {
  tab.onclick = rail[i].onclick = () => selectTab(i, false);
  tab.onkeydown = (event) => {
    const n = tabs.length;
    const dest = { Home: 0, End: n - 1, ArrowRight: (i + 1) % n, ArrowLeft: (i + n - 1) % n }[event.key];
    if (Number.isInteger(dest)) {
      event.preventDefault();
      selectTab(dest, true);
    }
  };
});

const zoom = $("#zoom");
for (const img of all(".screen img,.prose img")) {
  img.tabIndex = 0;
  img.dataset.zoom = "";
  img.setAttribute("role", "button");
  img.setAttribute("aria-label", "Увеличить · " + img.alt);
  img.onclick = () => {
    $("#zoom img").src = img.src;
    $("#zoom img").alt = img.alt;
    zoom.showModal();
  };
  img.onkeydown = (e) => {
    if (["Enter", " "].includes(e.key)) {
      e.preventDefault();
      img.click();
    }
  };
}
zoom.onclick = (e) => {
  if (e.target === zoom) zoom.close();
};

async function copy(text, node, button) {
  let message = "Скопировано";
  try {
    await navigator.clipboard.writeText(text);
  } catch {
    const range = document.createRange();
    range.selectNodeContents(node);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    message = "Выделено · Ctrl+C";
  }
  const span = button.querySelector("span");
  if (span) span.textContent = message;
  else button.dataset.message = message;
  button.setAttribute("aria-label", message);
  clearTimeout(button.resetTimer);
  button.resetTimer = setTimeout(() => {
    delete button.dataset.message;
    if (span) span.textContent = "Скопировать Markdown";
    button.setAttribute("aria-label", span ? span.textContent : "Скопировать команду");
  }, 2000);
}
for (const pre of all("pre[data-copy], .prose pre")) {
  const box = document.createElement("div"),
    button = document.createElement("button");
  box.className = "code";
  button.className = "copy";
  button.setAttribute("aria-label", "Скопировать команду");
  button.innerHTML =
    '<svg class="icon" aria-hidden="true" viewBox="0 0 24 24"><rect x="8" y="8" width="13" height="13" rx="3"/><path d="M5 16H4q-2 0-2-2V5q0-3 3-3h9q2 0 2 2v1"/></svg>';
  pre.before(box);
  box.append(pre, button);
  button.onclick = () => copy(pre.textContent.trimEnd(), pre, button);
}
if ($(".markdown")) {
  const button = $(".markdown");
  button.onclick = async () => {
    try {
      const response = await fetch("index.md");
      if (!response.ok) throw Error();
      const text = await response.text();
      await navigator.clipboard.writeText(text);
      button.querySelector("span").textContent = "Скопировано";
      setTimeout(() => (button.querySelector("span").textContent = "Скопировать Markdown"), 2000);
    } catch {
      location.assign("index.md");
    }
  };
}

const search = $("#search"),
  input = $("#search input"),
  results = $(".results");
let index;
const norm = (s) => s.toLowerCase().replaceAll("ё", "е").trim();
async function openSearch() {
  closeMenus();
  input.value = "";
  results.replaceChildren();
  search.showModal();
  input.focus();
  if (!index) {
    try {
      const res = await fetch(base + "assets/search.json");
      if (!res.ok) throw Error();
      index = await res.json();
      renderResults();
    } catch {
      results.textContent = "Не удалось загрузить поиск. Откройте его ещё раз.";
    }
  }
}
function renderResults() {
  if (!index) return;
  results.replaceChildren();
  const q = norm(input.value);
  if (!q) return;
  const words = q.split(/\s+/);
  const matches = index
    .filter((s) => {
      const content = norm(s.page + " " + s.title + " " + s.text);
      return words.every((w) => content.includes(w));
    })
    .sort((a, b) => Number(norm(b.title).includes(q)) - Number(norm(a.title).includes(q)));
  for (const s of matches.slice(0, 18)) {
    const a = document.createElement("a"),
      info = document.createElement("small");
    a.href = base + "docs/" + s.slug + "/#" + s.id;
    a.textContent = s.title;
    info.textContent = s.page;
    a.append(info);
    a.onclick = () => search.close();
    results.append(a);
  }
  if (!matches.length) {
    const p = document.createElement("p");
    p.textContent = "Совпадений нет. Попробуйте другое слово.";
    results.append(p);
  }
}
input.oninput = renderResults;
search.onclick = (e) => {
  if (e.target === search) search.close();
};
input.onkeydown = (e) => {
  if (e.key === "Enter") {
    e.preventDefault();
    results.querySelector("a")?.click();
  }
};
all(".find").forEach((btn) => (btn.onclick = openSearch));
document.addEventListener("keydown", (event) => {
  if (event.key === "Escape" && !$("dialog[open]")) closeMenus();
  if (search.open && ["ArrowUp", "ArrowDown"].includes(event.key)) {
    event.preventDefault();
    const list = [input, ...all(".results a")];
    const current = list.indexOf(document.activeElement);
    list[(current + (event.key === "ArrowUp" ? -1 : 1) + list.length) % list.length].focus();
  }
  if (
    !$("dialog[open]") &&
    ((event.key.toLowerCase() === "k" && (event.ctrlKey || event.metaKey)) || event.key === "/")
  ) {
    event.preventDefault();
    openSearch();
  }
});
if ($("#stars")) {
  fetch("https://api.github.com/repos/Reibik/remnashop-installer", { signal: AbortSignal.timeout(6000) })
    .then((res) => res.json())
    .then((data) => {
      if (Number.isInteger(data.stargazers_count)) $("#stars").textContent = data.stargazers_count;
    })
    .catch(() => {});
}
if (document.querySelector("[data-release]")) {
  publishedReleases({ signal: AbortSignal.timeout(6000) }).then((releases) => {
    for (const [channel, release] of Object.entries(releases)) {
      if (!release) continue;
      for (const link of document.querySelectorAll(`[data-release="${channel}"]`)) {
        link.querySelector("strong").textContent = release.tag;
        link.href = release.url;
      }
    }
  });
}
