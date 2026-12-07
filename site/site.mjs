import { publishedReleases } from "./releases.mjs";

for (const pre of document.querySelectorAll("pre[data-copy], .article pre")) {
  if (!navigator.clipboard) continue;
  const button = document.createElement("button");
  button.className = "copy";
  button.type = "button";
  button.textContent = "Копировать";
  pre.before(button);
  button.addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText(pre.textContent.trimEnd());
      button.textContent = "Скопировано";
    } catch {
      button.textContent = "Выделите команду";
    }
    window.setTimeout(() => { button.textContent = "Копировать"; }, 2500);
  });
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
