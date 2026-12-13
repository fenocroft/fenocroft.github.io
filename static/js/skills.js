const filters = document.getElementById("skill-filters");
const search = document.getElementById("skill-search");
const category = document.getElementById("skill-category");
const noMatch = document.getElementById("skill-no-match");
const cards = document.querySelectorAll("[data-skill-category]");

function filterSkills() {
  const query = search.value.trim().toLowerCase();
  let visible = 0;
  for (const card of cards) {
    const matchesCategory = !category.value || card.dataset.skillCategory === category.value;
    card.hidden = !matchesCategory || !card.textContent.toLowerCase().includes(query);
    if (!card.hidden) visible += 1;
  }
  noMatch.hidden = visible !== 0;
}

filters.hidden = false;
search.addEventListener("input", filterSkills);
category.addEventListener("change", filterSkills);
filterSkills();
