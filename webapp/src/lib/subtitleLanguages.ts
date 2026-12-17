// Add-ons and embedded tracks can use either two- or three-letter language codes.
// The first code is the value stored in the viewer's preferences.
export const subtitleLanguages = [
  ["en", "English", "eng"], ["es", "Spanish", "spa"], ["fr", "French", "fra", "fre"],
  ["de", "German", "deu", "ger"], ["it", "Italian", "ita"], ["pt", "Portuguese", "por"],
  ["ru", "Russian", "rus"], ["ja", "Japanese", "jpn"], ["ko", "Korean", "kor"],
  ["zh", "Chinese", "zho", "chi"], ["hi", "Hindi", "hin"], ["ar", "Arabic", "ara"],
  ["nl", "Dutch", "nld", "dut"], ["da", "Danish", "dan"], ["fi", "Finnish", "fin"],
  ["no", "Norwegian", "nor", "nb", "nob", "nn", "nno"], ["sv", "Swedish", "swe"],
  ["hu", "Hungarian", "hun"], ["pl", "Polish", "pol"], ["cs", "Czech", "ces", "cze"],
  ["el", "Greek", "ell", "gre"], ["he", "Hebrew", "heb", "iw"], ["id", "Indonesian", "ind", "in"],
  ["ro", "Romanian", "ron", "rum"], ["th", "Thai", "tha"], ["tr", "Turkish", "tur"],
  ["uk", "Ukrainian", "ukr"], ["vi", "Vietnamese", "vie"],
];

export function subtitleLanguage(value: string) {
  const code = value.trim().toLowerCase().split(/[-_]/, 1)[0];
  return subtitleLanguages.find(([id, name, ...aliases]) =>
    id === code || name.toLowerCase() === code || aliases.includes(code));
}

export function matchesSubtitleLanguage(value: string, preference: string): boolean {
  return (subtitleLanguage(value)?.[0] ?? value.toLowerCase()) ===
    (subtitleLanguage(preference)?.[0] ?? preference.toLowerCase());
}
