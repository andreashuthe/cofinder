// Aktualisiert highlight.js und die Themes in Resources/Highlight.
// Aufruf: npm pack @highlightjs/cdn-assets, entpacken, dann
//   npm install postcss && node tools/update-highlight.mjs <entpackter Ordner "package">
import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";
const postcss = createRequire(path.join(process.cwd(), "x.js"))("postcss");

const source = process.argv[2];
const target = path.join(path.dirname(new URL(import.meta.url).pathname), "../Resources/Highlight");
const themes = [
  ["github", "GitHub Light"], ["atom-one-light", "Atom One Light"], ["xcode", "Xcode"], ["vs", "Visual Studio"],
  ["intellij-light", "IntelliJ Light"], ["stackoverflow-light", "Stack Overflow Light"], ["tokyo-night-light", "Tokyo Night Light"],
  ["rose-pine-dawn", "Rosé Pine Dawn"], ["a11y-light", "A11y Light (hoher Kontrast)"], ["base16/solarized-light", "Solarized Light"],
  ["base16/gruvbox-light-medium", "Gruvbox Light"],
  ["github-dark", "GitHub Dark"], ["atom-one-dark", "Atom One Dark"], ["vs2015", "Visual Studio Dark"], ["androidstudio", "Android Studio"],
  ["monokai-sublime", "Monokai Sublime"], ["nord", "Nord"], ["night-owl", "Night Owl"], ["tokyo-night-dark", "Tokyo Night Dark"],
  ["rose-pine", "Rosé Pine"], ["stackoverflow-dark", "Stack Overflow Dark"], ["a11y-dark", "A11y Dark (hoher Kontrast)"],
  ["base16/dracula", "Dracula"], ["base16/solarized-dark", "Solarized Dark"], ["base16/gruvbox-dark-medium", "Gruvbox Dark"]
];
const named = { gold: "#ffd700", black: "#000000", white: "#ffffff", red: "#ff0000", green: "#008000", blue: "#0000ff", navy: "#000080", gray: "#808080", grey: "#808080" };

function color(value) {
  value = value.replace("!important", "").trim().toLowerCase();
  if (named[value]) return named[value];
  if (/^#[0-9a-f]{3}$/.test(value)) return "#" + [...value.slice(1)].map((c) => c + c).join("");
  if (/^#[0-9a-f]{6}/.test(value)) return value.slice(0, 7);
  const rgb = /^rgba?\((\d+),\s*(\d+),\s*(\d+)/.exec(value);
  if (rgb) return "#" + rgb.slice(1).map((n) => Number(n).toString(16).padStart(2, "0")).join("");
  if (value !== "inherit") console.warn("Unbekannte Farbe:", value);
  return null;
}

const notices = [];
const result = themes.map(([id, name]) => {
  const theme = { id, name, background: null, foreground: null, dark: false, rules: [] };
  const css = postcss.parse(fs.readFileSync(path.join(source, "styles", id + ".css"), "utf8"));
  css.walkComments((c) => { if (/author|licen|copyright|maintainer/i.test(c.text)) notices.push(`${name}\n${c.text.trim()}`); });
  css.walkRules((rule) => {
    if (rule.parent.type === "atrule") return; // Sonderregeln, z. B. für Windows-Kontrastmodus
    const style = {};
    rule.walkDecls((d) => {
      if (d.prop === "color") style.color = color(d.value);
      if (d.prop === "background" || d.prop === "background-color") style.background = color(d.value);
      if (d.prop === "font-weight") style.bold = /bold|[6-9]00/.test(d.value);
      if (d.prop === "font-style") style.italic = d.value === "italic";
    });
    for (const selector of rule.selectors) {
      if (/[:>~+*[]|^pre|code\.hljs/.test(selector)) continue;
      if (selector === ".hljs") {
        theme.background = style.background ?? theme.background;
        theme.foreground = style.color ?? theme.foreground;
        continue;
      }
      const steps = selector.trim().split(/\s+/).filter((s) => s !== ".hljs").map((s) => s.split(".").filter(Boolean));
      if (!steps.length || !steps.every((s) => s.length)) continue;
      const key = JSON.stringify(steps);
      let known = theme.rules.find((r) => JSON.stringify(r.path) === key);
      if (!known) theme.rules.push((known = { path: steps }));
      for (const part of ["color", "bold", "italic"]) if (style[part] != null) known[part] = style[part];
    }
  });
  theme.rules = theme.rules.filter((r) => r.color || r.bold || r.italic);
  if (!theme.background || !theme.foreground) throw new Error("Grundfarben fehlen: " + id);
  const [r, g, b] = [1, 3, 5].map((i) => parseInt(theme.background.slice(i, i + 2), 16));
  theme.dark = 0.299 * r + 0.587 * g + 0.114 * b < 128;
  return theme;
});

const core = fs.readFileSync(path.join(source, "highlight.min.js"), "utf8");
const extra = fs.readdirSync(path.join(source, "languages")).filter((f) => f.endsWith(".min.js")).sort()
  .map((f) => fs.readFileSync(path.join(source, "languages", f), "utf8"));
fs.writeFileSync(path.join(target, "highlight.min.js"), [core, ...extra].join("\n"));
fs.writeFileSync(path.join(target, "themes.json"), JSON.stringify(result));
const version = JSON.parse(fs.readFileSync(path.join(source, "package.json"), "utf8")).version;
fs.writeFileSync(path.join(target, "LICENSE-highlightjs.txt"),
  `highlight.js ${version}\nhttps://highlightjs.org\n\n` + fs.readFileSync(path.join(source, "LICENSE"), "utf8")
  + "\n\nHinweise der Themes\n===================\n\n" + notices.join("\n\n"));
console.log(`highlight.js ${version}, ${result.length} Themes`);
