// Verbindet highlight.js mit CoFinder: liefert Farbabschnitte statt HTML.
var CoFinder = (function () {
  "use strict";
  var byName = {
    dockerfile: "dockerfile", containerfile: "dockerfile", makefile: "makefile", gnumakefile: "makefile",
    "cmakelists.txt": "cmake", gemfile: "ruby", rakefile: "ruby", podfile: "ruby", fastfile: "ruby",
    jenkinsfile: "groovy", ".bashrc": "bash", ".bash_profile": "bash", ".zshrc": "bash", ".zprofile": "bash",
    ".profile": "bash", ".gitconfig": "ini", ".editorconfig": "ini", ".npmrc": "ini", ".env": "ini",
    ".babelrc": "json", ".eslintrc": "json", ".prettierrc": "json", "nginx.conf": "nginx"
  };
  var byExtension = {
    m: "objectivec", vue: "xml", plist: "xml", xib: "xml", storyboard: "xml", entitlements: "xml", wsdl: "xml",
    fxml: "xml", csproj: "xml", iml: "xml", jsonc: "json", json5: "json", webmanifest: "json", ipynb: "json",
    lock: "", conf: "ini", cfg: "ini", properties: "properties", tf: "ini", command: "bash", ksh: "bash",
    ddl: "sql", pks: "sql", pkb: "sql", ts: "typescript", mts: "typescript", cts: "typescript", txt: "", log: "", csv: "", tsv: ""
  };

  function language(fileName, firstLine) {
    var name = fileName.toLowerCase();
    if (Object.prototype.hasOwnProperty.call(byName, name)) return byName[name];
    if (/^dockerfile\./.test(name)) return "dockerfile";
    var dot = name.lastIndexOf(".");
    var extension = dot > 0 ? name.slice(dot + 1) : "";
    var found = Object.prototype.hasOwnProperty.call(byExtension, extension) ? byExtension[extension] : extension;
    if (found && hljs.getLanguage(found)) return canonical(found);
    if (extension) return "";
    var shebang = /^#!.*?\b(bash|zsh|sh|python|node|ruby|perl|php|swift)/.exec(firstLine);
    if (shebang) return { zsh: "bash", sh: "bash", node: "javascript" }[shebang[1]] || shebang[1];
    return /^<\?xml/.test(firstLine) ? "xml" : "";
  }

  // Aus einem Kurznamen wie „yml“ den Namen der Sprache machen.
  function canonical(alias) {
    if (hljs.listLanguages().indexOf(alias) >= 0) return alias;
    var wanted = hljs.getLanguage(alias);
    return hljs.listLanguages().filter(function (id) { return hljs.getLanguage(id) === wanted; })[0] || "";
  }

  function languages() {
    return hljs.listLanguages().map(function (id) { return [id, hljs.getLanguage(id).name || id]; })
      .sort(function (a, b) { return a[1].toLowerCase() < b[1].toLowerCase() ? -1 : 1; });
  }

  // Passt die spezifischste Regel, deren Klassen alle am Element und deren Vorfahren weiter außen stehen.
  function resolve(stack, rules) {
    for (var depth = stack.length; depth > 0; depth--) {
      var best = -1, weight = 0;
      for (var i = 0; i < rules.length; i++) {
        var path = rules[i].path;
        if (!hasAll(stack[depth - 1], path[path.length - 1])) continue;
        var level = depth - 2, step = path.length - 2, total = path[path.length - 1].length;
        for (; step >= 0 && level >= 0; level--) {
          if (hasAll(stack[level], path[step])) { total += path[step].length; step--; }
        }
        if (step < 0 && total >= weight) { best = i; weight = total; }
      }
      if (best >= 0) return best;
    }
    return -1;
  }

  function hasAll(classes, wanted) {
    return wanted.every(function (name) { return classes.indexOf(name) >= 0; });
  }

  var entities = { "&amp;": 1, "&lt;": 1, "&gt;": 1, "&quot;": 1, "&#x27;": 1 };

  /// Ergebnis: [Start, Länge, Regel, …] in UTF-16-Einheiten, wie NSRange zählt.
  function highlight(code, id, rules) {
    var html = hljs.highlight(code, { language: id, ignoreIllegals: true }).value;
    var token = /<span class="([^"]*)">|<\/span>|&(?:amp|lt|gt|quot|#x27);|[^<&]+/g;
    var stack = [], cache = {}, output = [], position = 0, current = -1, match;
    function lookup() {
      var key = stack.map(function (classes) { return classes.join(" "); }).join(">");
      if (cache[key] === undefined) cache[key] = resolve(stack, rules);
      return cache[key];
    }
    while ((match = token.exec(html))) {
      if (match[1] !== undefined) { stack.push(match[1].split(" ")); current = lookup(); continue; }
      if (match[0] === "</span>") { stack.pop(); current = stack.length ? lookup() : -1; continue; }
      var length = entities[match[0]] || match[0].length;
      if (current >= 0) {
        var end = output.length;
        if (end && output[end - 1] === current && output[end - 3] + output[end - 2] === position) output[end - 2] += length;
        else output.push(position, length, current);
      }
      position += length;
    }
    // Stimmt die Länge nicht, wären alle Farben verschoben. Dann lieber keine.
    return position === code.length ? output : [];
  }

  return {
    language: language,
    languages: function () { return JSON.stringify(languages()); },
    highlight: function (code, id, rules) { return JSON.stringify(highlight(code, id, JSON.parse(rules))); }
  };
})();
