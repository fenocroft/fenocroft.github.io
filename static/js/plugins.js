const filters = document.getElementById("plugin-filters");
const search = document.getElementById("plugin-search");
const tier = document.getElementById("plugin-tier");
const noMatch = document.getElementById("plugin-no-match");
const cards = document.querySelectorAll("[data-plugin-tier]");

function filterPlugins() {
  const query = search.value.trim().toLowerCase();
  let visible = 0;
  for (const card of cards) {
    const matchesTier = !tier.value || card.dataset.pluginTier === tier.value;
    card.hidden = !matchesTier || !card.textContent.toLowerCase().includes(query);
    if (!card.hidden) visible += 1;
  }
  noMatch.hidden = visible !== 0;
}

filters.hidden = false;
search.addEventListener("input", filterPlugins);
tier.addEventListener("change", filterPlugins);
filterPlugins();
