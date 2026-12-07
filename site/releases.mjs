export const repository = "https://github.com/Reibik/remnashop-installer";
const api = "https://api.github.com/repos/Reibik/remnashop-installer/releases";

export async function publishedReleases({ token, signal } = {}) {
  const headers = { Accept: "application/vnd.github+json" };
  if (token) headers.Authorization = `Bearer ${token}`;
  async function get(url) {
    const response = await fetch(url, { headers, signal });
    if (!response.ok) throw new Error(`GitHub Releases: ${response.status}`);
    return response.json();
  }
  const [stable, list] = await Promise.allSettled([get(`${api}/latest`), get(`${api}?per_page=30`)]);
  function choose(release, preview) {
    if (!release || release.draft || release.prerelease !== preview) return null;
    if (!/^v\d+\.\d+\.\d+(?:-(?:alpha|beta|rc)\.\d+)?$/.test(release.tag_name)) return null;
    const tag = release.tag_name;
    return { tag, url: `${repository}/releases/tag/${tag}` };
  }
  const candidates = list.status === "fulfilled" && Array.isArray(list.value) ? list.value : [];
  return {
    stable: choose(stable.value, false),
    preview: candidates.filter((release) => release.target_commitish === "dev")
      .map((release) => choose(release, true)).find(Boolean) ?? null,
  };
}
