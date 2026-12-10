/** Compare titles independently of case, accents, punctuation, and repeated spaces. */
export function normalizeSearchTitle(value: string): string {
  return value.normalize("NFKD").toLowerCase()
    .replace(/\p{M}+/gu, "")
    .replace(/['’]/g, "")
    .replace(/&/g, " and ")
    .replace(/[^\p{L}\p{N}]+/gu, " ")
    .trim();
}

export const EXACT_TITLE = 0;

/** Accept title matches only. The last query word can be incomplete while someone types. */
export function searchTitleRank(title: string, query: string): number | undefined {
  if (!query) return;
  if (title === query) return EXACT_TITLE;
  if (title.startsWith(query + " ")) return 1;
  if ((" " + title + " ").includes(" " + query + " ")) return 2;
  // These scripts commonly omit spaces between words in titles.
  if (/[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}]/u.test(query) && title.includes(query)) return 2;

  const words = query.split(" ");
  const last = words.pop()!;
  for (const word of title.split(" ")) {
    if (words.length) {
      if (word === words[0]) words.shift();
    } else if (word === last || (last.length >= 2 && word.startsWith(last))) {
      return 3;
    }
  }
}
