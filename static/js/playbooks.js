const filters = document.getElementById("playbook-filters");
const search = document.getElementById("playbook-search");
const category = document.getElementById("playbook-category");
const noMatch = document.getElementById("playbook-no-match");
const cards = document.querySelectorAll("[data-playbook-category]");

function filterPlaybooks() {
  const query = search.value.trim().toLowerCase();
  let visible = 0;
  for (const card of cards) {
    const matchesCategory = !category.value || card.dataset.playbookCategory === category.value;
    card.hidden = !matchesCategory || !card.textContent.toLowerCase().includes(query);
    if (!card.hidden) visible += 1;
  }
  noMatch.hidden = visible !== 0;
}

filters.hidden = false;
search.addEventListener("input", filterPlaybooks);
category.addEventListener("change", filterPlaybooks);
filterPlaybooks();
