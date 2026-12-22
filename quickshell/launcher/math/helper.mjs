// The launcher's "=" mode (services/Launcher.qml): one long-running process.
//
// Reads one JSON request per line on stdin:
//   {"id": 3, "expr": "int x^2 dx", "color": "#e6e1e5"}
// and answers with one JSON line on stdout:
//   {"id": 3, "ok": true, "result": "x^3/3 + C",
//    "inSvg": {"file": "/run/…/3-in.svg", "w": 60, "h": 40}, "outSvg": {…}}
// (an svg is null when it couldn't be typeset).
//
// The expression is typed Desmos-style (AsciiMath: sqrt, int, sum, pi, sin,
// x^2, a/b…) or as LaTeX (anything with a backslash). It's translated to
// qalc's syntax and computed by qalc (libqalculate: units, currencies,
// solving, calculus). Both the expression and the answer are typeset by
// MathJax into SVG files that the launcher shows.
import { createRequire } from "node:module";
import { execFile } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import readline from "node:readline";

const require = createRequire(import.meta.url);
const { mathjax } = require("mathjax-full/js/mathjax.js");
const { TeX } = require("mathjax-full/js/input/tex.js");
const { AsciiMath } = require("mathjax-full/js/input/asciimath.js");
const { SVG } = require("mathjax-full/js/output/svg.js");
const { liteAdaptor } = require("mathjax-full/js/adaptors/liteAdaptor.js");
const { RegisterHTMLHandler } = require("mathjax-full/js/handlers/html.js");
const { AllPackages } = require("mathjax-full/js/input/tex/AllPackages.js");

const adaptor = liteAdaptor();
RegisterHTMLHandler(adaptor);
const texDoc = mathjax.document("", {
    InputJax: new TeX({ packages: AllPackages.filter(p => p !== "bussproofs") }),
    OutputJax: new SVG({ fontCache: "none" }),
});
// AsciiMath makes letters it has no name for (ℏ) operators: upright, with
// operator spacing. Draw them like TeX's variables (italic, no spacing), so
// "hbar" and "\hbar" look the same. (A render action between compile and
// typeset: AsciiMath doesn't run postFilters.)
const AM_LETTERS = new Set(["\u210F"]);
const fixLetters = item => {
    const found = [];
    item.root?.walkTree(node => { if (node.isKind("mo") && AM_LETTERS.has(node.getText())) found.push(node); });
    for (const mo of found) {
        const f = mo.factory;
        const mi = f.create("mi", {}, [f.create("text").setText(mo.getText())]);
        mi.setProperty("variantForm", true);   // TeX's \hbar glyph
        mo.parent.replaceChild(mi, mo);
    }
};
const amDoc = mathjax.document("", {
    InputJax: new AsciiMath(),
    OutputJax: new SVG({ fontCache: "none" }),
    renderActions: { fixLetters: [25, doc => { for (const m of doc.math) fixLetters(m); }, m => fixLetters(m)] },
});

const OUT = path.join(process.env.XDG_RUNTIME_DIR || "/tmp", "launcher-math");
fs.mkdirSync(OUT, { recursive: true });
for (const f of fs.readdirSync(OUT)) fs.rmSync(path.join(OUT, f), { force: true });
const EX = 8;   // px per ex in the SVG files (the launcher scales them anyway)

// ---------- typesetting ----------

// Plain keywords inside LaTeX ("\\frac{1}{2} + int_0^1 x dx"): make them commands.
const KEYWORDS = "int|iint|oint|sum|prod|lim|sin|cos|tan|sec|csc|cot|arcsin|arccos|arctan|sinh|cosh|tanh|" +
    "ln|log|exp|det|min|max|pi|theta|alpha|beta|gamma|delta|lambda|mu|sigma|phi|omega|infty";
function texKeywords(src) {
    let s = src.replace(new RegExp(`(?<![\\\\a-zA-Z])(${KEYWORDS})(?![a-zA-Z])`, "g"), "\\$1")
               .replace(/(?<![\\a-zA-Z])oo(?![a-zA-Z])/g, "\\infty")
               .replace(/\*/g, "\\cdot ");                 // like AsciiMath's *
    // sqrt(x) → \sqrt{x}
    for (let guard = 0; guard < 20; guard++) {
        const m = /(?<!\\)\bsqrt\(/.exec(s);
        if (!m) break;
        const i = m.index + 4, j = closing(s, i);
        if (j < 0) break;
        s = s.slice(0, m.index) + `\\sqrt{${s.slice(i + 1, j)}}` + s.slice(j + 1);
    }
    return s;
}

// Functions AsciiMath already typesets (upright name or a symbol).
const AM_FUNCS = new Set(("sin cos tan sec csc cot arcsin arccos arctan sinh cosh tanh sech csch coth " +
    "exp log ln det dim mod gcd lcm lub glb min max sqrt root abs floor ceil norm").split(" "));

// qalc's matrix syntax [1, 2; 3, 4] (or [1 2; 3 4]) → AsciiMath's
// [[1, 2], [3, 4]], which typesets as a matrix.
function matrixToAscii(s) {
    return s.replace(/\[([^\[\]]*;[^\[\]]*)\]/g, (_, m) => "[" + m.split(/\s*;\s*/)
        .map(row => `[${row.trim().split(/\s*,\s*|\s+/).join(", ")}]`).join(", ") + "]");
}

// Binomials and permutations, however they're written: "5 choose 3",
// nCr(5, 3), C(5, 3), binom(5, 3), 5C3 (and nPr / P(5, 3) / 5P3). `fmt` gets
// (kind, n, k) with kind "C" or "P" and returns the replacement.
const OPERAND = String.raw`(\d+(?:\.\d+)?|[a-zA-Z]\w*|\([^()]*\))`;
function combinatorics(s, fmt) {
    return s
        .replace(new RegExp(`${OPERAND}\\s+choose\\s+${OPERAND}`, "g"), (_, n, k) => fmt("C", n, k))
        .replace(/\b(?:nCr|ncr|C|binom|binomial|comb)\(([^(),]+),\s*([^()]+)\)/g, (_, n, k) => fmt("C", n.trim(), k.trim()))
        .replace(/\b(?:nPr|npr|P|perm)\(([^(),]+),\s*([^()]+)\)/g, (_, n, k) => fmt("P", n.trim(), k.trim()))
        .replace(/\b(\d+)\s*([CP])\s*(\d+)\b/g, (_, n, c, k) => fmt(c, n, k));
}
const unparen = v => v.replace(/^\((.*)\)$/, "$1");

function typeset(src, tex, color) {
    if (!src.trim()) return null;
    if (tex) src = texKeywords(src);
    else src = combinatorics(matrixToAscii(src),                  // (5 over 3) / P(5, 3)
                    (c, n, k) => c === "C" ? `((${unparen(n)}),(${unparen(k)}))` : `"P"(${unparen(n)}, ${unparen(k)})`)
                  .replace(/\s+(at|where)\s+/g, ' " $1 " ')    // words, not a*t
                  .replace(/\bcbrt\(/g, "root(3)(")              // AsciiMath has no cbrt
                  .replace(/\bhbar\b/g, "ℏ")                      // not h with a bar over "ar"
                  .replace(/\broot\(([^(),]+),\s*([^()]+)\)/g, "root($2)($1)")   // qalc's root(x, n)
                  .replace(/\blog(2|10)\(/g, "log_$1(")
                  // Other function names AsciiMath doesn't know (rand,
                  // randbetween, gcd-likes...): upright words, not r·a·n·d.
                  .replace(/\b([a-zA-Z]{2,}\d*)(?=\()/g, (w, name) => AM_FUNCS.has(name) ? w : `"${name}"`);
    try {
        const doc = tex ? texDoc : amDoc;
        const node = doc.convert(src, { display: true, em: 2 * EX, ex: EX, containerWidth: 4000 });
        let svg = adaptor.innerHTML(node);
        if (/data-mjx-error|merror/.test(svg)) return null;
        // Qt's SVG renderer: sizes in px, no currentColor.
        svg = svg.replace(/(width|height)="([\d.]+)ex"/g, (_, k, v) => `${k}="${(parseFloat(v) * EX).toFixed(2)}px"`)
                 .replace(/currentColor/g, color)
                 .replace(/ style="[^"]*"/, "");
        if (!/xmlns=/.test(svg)) svg = svg.replace("<svg", '<svg xmlns="http://www.w3.org/2000/svg"');
        return svg;
    } catch (e) {
        return null;
    }
}

// Several typeset lines stacked into one SVG, left-aligned. Qt's SVG
// renderer (Tiny 1.2) has no nested <svg>, so each line's content goes in a
// <g> that maps its viewBox onto its px box.
function stackSvgs(svgs, gap) {
    svgs = svgs.filter(Boolean);
    if (svgs.length < 2) return svgs[0] ?? null;
    let y = 0, width = 0, body = "";
    for (const svg of svgs) {
        const w = parseFloat(/width="([\d.]+)px"/.exec(svg)?.[1] ?? "0");
        const h = parseFloat(/height="([\d.]+)px"/.exec(svg)?.[1] ?? "0");
        const vb = (/viewBox="([^"]+)"/.exec(svg)?.[1] ?? `0 0 ${w} ${h}`).split(/[\s,]+/).map(Number);
        const inner = svg.replace(/^[\s\S]*?<svg[^>]*>/, "").replace(/<\/svg>\s*$/, "");
        const sx = w / vb[2], sy = h / vb[3];
        body += `<g transform="translate(0 ${y.toFixed(2)}) scale(${sx} ${sy}) translate(${-vb[0]} ${-vb[1]})">${inner}</g>`;
        y += h + gap;
        width = Math.max(width, w);
    }
    const height = y - gap;
    return `<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="${width.toFixed(2)}px" height="${height.toFixed(2)}px" viewBox="0 0 ${width.toFixed(2)} ${height.toFixed(2)}">${body}</svg>`;
}

let fileNo = 0;
const written = [];
// Writes the SVG; returns {file, w, h} (its size in px) or null.
function writeSvg(svg, tag) {
    if (!svg) return null;
    const f = path.join(OUT, `${++fileNo}-${tag}.svg`);
    fs.writeFileSync(f, svg);
    written.push(f);
    while (written.length > 40) fs.rmSync(written.shift(), { force: true });
    const w = parseFloat(/width="([\d.]+)px"/.exec(svg)?.[1] ?? "0");
    const h = parseFloat(/height="([\d.]+)px"/.exec(svg)?.[1] ?? "0");
    return { file: f, w, h };
}

// ---------- input → qalc ----------

// Close brackets left open, innermost first. A trailing "dx" (an
// integral's) stays outside them: "int e^(-x^2 dx" → "int e^(-x^2) dx".
function autoClose(s) {
    const pairs = { "(": ")", "[": "]", "{": "}" }, stack = [];
    for (let i = 0; i < s.length; i++) {
        const c = s[i];
        if (s[i - 1] === "\\") continue;            // \{ \} in TeX are characters
        if (pairs[c]) stack.push(pairs[c]);
        else if (stack.length && c === stack[stack.length - 1]) stack.pop();
    }
    if (!stack.length) return s;
    const closers = stack.reverse().join("");
    const dx = /\bint(?![a-zA-Z0-9])|\\int/.test(s) ? /(\s*\*?\s*\bd[a-zA-Z]\s*)$/.exec(s) : null;
    return dx ? s.slice(0, dx.index) + closers + dx[1] : s + closers;
}

// The matching closing bracket for the one at s[i].
function closing(s, i) {
    const open = s[i], close = { "(": ")", "{": "}", "[": "]" }[open];
    let depth = 0;
    for (let j = i; j < s.length; j++) {
        if (s[j] === open) depth++;
        else if (s[j] === close && --depth === 0) return j;
    }
    return -1;
}

// A bound after _ or ^: {…}, (…) or one token.
function bound(s, i) {
    if (s[i] === "{" || s[i] === "(") {
        const j = closing(s, i);
        if (j > 0) return [s.slice(i + 1, j), j + 1];
    }
    const m = /^(-?[\w.]+|\\?[a-zA-Z]+|.)/.exec(s.slice(i));
    return [m[0], i + m[0].length];
}

// LaTeX → plain (AsciiMath-like) syntax, which then goes through plainToQalc.
function texToPlain(s) {
    let out = s.replace(/\\left|\\right|\\,|\\;|\\!|\\ |\\displaystyle/g, " ")
               .replace(/\\(cdot|times)/g, "*").replace(/\\div/g, "/")
               .replace(/\\infty/g, "oo").replace(/\\le(q)?\b/g, "<=").replace(/\\ge(q)?\b/g, ">=")
               .replace(/\\neq?\b/g, "!=").replace(/\\pm/g, "+-")
               .replace(/\\operatorname\{(\w+)\}/g, "$1");
    // \frac{a}{b}, \sqrt[n]{x}, \sqrt{x}, innermost first.
    for (let guard = 0; guard < 50; guard++) {
        const m = /\\(d|t)?frac\s*\{/.exec(out) || /\\sqrt\s*[\[{]/.exec(out);
        if (!m) break;
        let i = m.index + m[0].length - 1;
        if (m[0].includes("frac")) {
            const j = closing(out, i);
            const k = out.indexOf("{", j);
            const l = closing(out, k);
            if (j < 0 || k < 0 || l < 0) break;
            out = out.slice(0, m.index) + `((${out.slice(i + 1, j)})/(${out.slice(k + 1, l)}))` + out.slice(l + 1);
        } else if (out[i] === "[") {
            const j = closing(out, i);
            const k = out.indexOf("{", j);
            const l = closing(out, k);
            if (j < 0 || k < 0 || l < 0) break;
            out = out.slice(0, m.index) + `root(${out.slice(k + 1, l)}, ${out.slice(i + 1, j)})` + out.slice(l + 1);
        } else {
            const j = closing(out, i);
            if (j < 0) break;
            out = out.slice(0, m.index) + `sqrt(${out.slice(i + 1, j)})` + out.slice(j + 1);
        }
    }
    return out.replace(/\\([a-zA-Z]+)/g, "$1").replace(/[{}]/g, m => (m === "{" ? "(" : ")"));
}

// A bound variable for qalc: x, y, z as they are, any other letter escaped.
const esc = v => (/^[xyz]$/.test(v) ? v : "\\" + v);
const escVar = (f, v) => (/^[xyz]$/.test(v) ? f : f.replace(new RegExp(`\\b${v}\\b`, "g"), "\\" + v));

// int / sum / prod / d/dx in the typed syntax → qalc functions.
function plainToQalc(s) {
    s = s.replace(/×|·/g, "*").replace(/÷/g, "/").replace(/−/g, "-").replace(/\boo\b/g, "infinity");
    // "15% of 80": qalc reads "of" as something else; it's 15% * 80.
    s = s.replace(/%\s*of\b/g, "% *");
    // "2 kWh in J": convert, like "to" (qalc reads this "in" as inches). A
    // trailing "5 in", or "5 in to cm", stays inches.
    if (!/\sto\s/.test(s)) s = s.replace(/(\S)\s+in\s+(?=[A-Za-z$€£¥])/, "$1 to ");
    // "5 choose 3" would be 5 * chain * byte * ...: qalc's comb / perm.
    s = combinatorics(s, (c, n, k) => `${c === "C" ? "comb" : "perm"}(${n}, ${k})`);

    // "... at x = 2" (or "where"): evaluate there. qalc would read "at" as
    // attotonnes. For a derivative: diff(f, x, 1, 2); otherwise qalc's own
    // "where x = 2".
    let at = null;
    s = s.replace(/\s+(?:at|where)\s+([a-zA-Z])\s*=\s*(.+)$/, (_, v, a) => { at = { v, a: a.trim() }; return ""; });

    // d/dx f  →  diff(f, x)   (at a point: diff(f, x, 1, a))
    let diffed = false;
    s = s.replace(/\bd\/d([a-zA-Z])\s*(.+)$/, (_, v, f) => {
        diffed = true;
        const g = escVar(f, v), ev = esc(v);
        return at && at.v === v ? `diff(${g}, ${ev}, 1, ${at.a})` : `diff(${g}, ${ev})`;
    });
    if (at && !(diffed && s.includes(`, 1, ${at.a})`))) s += ` where ${at.v} = ${at.a}`;

    // int_a^b f dx  /  int f dx  →  integrate(f, x[, a, b])
    let m = /\bint(?![a-zA-Z0-9])/.exec(s);   // also "int_0^1" (_ is a word char)
    if (m) {
        let i = m.index + 3, lo = null, hi = null;
        for (let pass = 0; pass < 2; pass++) {
            if (s[i] === "_") [lo, i] = bound(s, i + 1);
            else if (s[i] === "^") [hi, i] = bound(s, i + 1);
        }
        const rest = s.slice(i);
        const d = /^(.*?)\s*\*?\s*d([a-zA-Z])\s*$/.exec(rest);
        const body = d ? d[1] : rest;
        const v = d ? d[2] : "x";
        // qalc: integrate(f, lower, upper, var); "undefined" bounds for an
        // antiderivative. x/y/z are qalc unknowns; other letters are units
        // or constants (t = tonne, i = imaginary unit), so escape them (\t).
        const ev = esc(v);
        const f = escVar(body.trim(), v);
        s = s.slice(0, m.index) + (lo !== null && hi !== null
            ? `integrate(${f}, ${lo}, ${hi}, ${ev})`
            : `integrate(${f}, undefined, undefined, ${ev})`);
    }

    // sum_(i=1)^n f  →  sum(f, 1, n, i)   (same for prod → product)
    m = /\b(sum|prod)(?![a-zA-Z0-9])/.exec(s);
    if (m) {
        let i = m.index + m[0].length, lo = null, hi = null;
        for (let pass = 0; pass < 2; pass++) {
            if (s[i] === "_") [lo, i] = bound(s, i + 1);
            else if (s[i] === "^") [hi, i] = bound(s, i + 1);
        }
        const lv = lo ? /^\s*([a-zA-Z])\s*=\s*(.+)$/.exec(lo) : null;
        if (lv && hi !== null) {
            const fn = m[1] === "sum" ? "sum" : "product";
            const v = lv[1];
            s = s.slice(0, m.index) + `${fn}(${escVar(s.slice(i).trim(), v)}, ${lv[2]}, ${hi}, ${esc(v)})`;
        }
    }
    return s;
}

// qalc's plain answer → AsciiMath for typesetting.
function resultToAscii(r) {
    return matrixToAscii(r).replace(/\s*\|\|\s*/g, " \\ \\ \\ ")     // "x = 2 || x = -2"
            .replace(/\binfinity\b/g, "oo")
            .replace(/≈/g, "~~")
            .replace(/\bcbrt\(/g, "root(3)(")         // AsciiMath has no cbrt
            .replace(/\bsqrt\(/g, "sqrt(");
}

// ---------- qalc ----------

function qalc(expr) {
    return new Promise(resolve => {
        // Symbolic answers (integrals, derivatives, solving) keep exact
        // fractions (x^3 / 3, not 0.3333333333x^3); plain arithmetic stays
        // decimal.
        const symbolic = /\b(integrate|diff|sum|product)\(|=/.test(expr);
        const args = ["-t", "-s", "unicode off", "-s", "upxrates 0"];
        if (symbolic) args.push("-s", "fractions exact");
        execFile("qalc", [...args, expr],
            { timeout: 4000, env: { ...process.env, LANG: "C.UTF-8" } },
            (err, stdout, stderr) => {
                if (err && err.code === "ENOENT") return resolve({ ok: false, error: "qalc isn't installed (sudo dnf install qalculate)" });
                const out = (stdout || "").trim().split("\n").filter(Boolean);
                const warn = (stderr || "").trim();
                if (!out.length) return resolve({ ok: false, error: warn || "No result" });
                // Escaped variables come back quoted ('t'): unquote.
                resolve({ ok: true, result: out[out.length - 1].trim().replace(/'([a-zA-Z])'/g, "$1")
                    .replace(/=\s*approx\.\s*/g, "≈ ").replace(/\bapprox\.\s*/g, "≈ ")
                    // Vectors/matrices: qalc separates elements with two
                    // spaces ([1  8  9]); commas, so they don't run together.
                    .replace(/\[[^\[\]]*\]/g, v => v.replace(/ {2,}/g, ", ")), warning: warn });
            });
    });
}

// qalc reads a word it doesn't know as units run together: "prod" is a
// picorod, "choose" chain*byte*byte*second*e. Each word of the expression
// (not function names) is parsed alone once; one that came apart like that
// makes the whole answer nonsense. Real compound units (kWh, Nm, mAh) come
// apart too, but without spaces and with capitals.
const wordOk = new Map();
const PLAIN_WORDS = new Set(["to", "in", "where", "at", "or", "and", "mod", "undefined", "infinity"]);
function checkWord(w) {
    if (wordOk.has(w)) return wordOk.get(w);
    const p = new Promise(resolve => {
        execFile("qalc", ["-s", "unicode off", "-s", "upxrates 0", w],
            { timeout: 3000, env: { ...process.env, LANG: "C.UTF-8" } }, (err, stdout) => {
                const parsed = (stdout || "").trim().split("\n").pop().split(" = ")[0];
                resolve(!(/ \* /.test(parsed) || (w === w.toLowerCase() && parsed.includes("*"))));
            });
    });
    wordOk.set(w, p);
    return p;
}
async function unknownWord(qexpr) {
    const words = [...new Set((qexpr.replace(/"[^"]*"/g, "").match(/\b[A-Za-z_]{2,}\b(?!\s*\()/g) || [])
        .filter(w => !PLAIN_WORDS.has(w) && !/^[xyz]+$/.test(w)))];
    const ok = await Promise.all(words.map(checkWord));
    return words.find((w, i) => !ok[i]) ?? null;
}

// A keyword typed alone: how to use it, not qalc's guess (prod = picorod).
const HINTS = {
    sum: "Sum: sum_(i=1)^10 i", prod: "Product: prod_(i=1)^5 i",
    int: "Integral: int_0^1 x^2 dx", integrate: "Integral: int_0^1 x^2 dx",
    lim: "Limit: lim(sin(x)/x, x, 0)", diff: "Derivative: d/dx x^2",
    choose: "Binomial: 5 choose 3", ncr: "Binomial: 5 choose 3", npr: "Permutations: nPr(5, 3)",
};

// ---------- main loop ----------

const rl = readline.createInterface({ input: process.stdin });
let latest = 0;
rl.on("line", async line => {
    let req;
    try { req = JSON.parse(line); } catch (e) { return; }
    latest = req.id;
    const expr = (req.expr || "").trim();
    const color = req.color || "#ffffff";
    const tex = expr.includes("\\");
    // Unclosed brackets are closed for you (typing "int e^(-x^2" works).
    const closed = autoClose(expr);
    const plain = tex ? texToPlain(closed) : closed;
    const reply = { id: req.id, expr, ok: false, result: "", error: "", inSvg: null, outSvg: null };
    if (!expr) return console.log(JSON.stringify(reply));

    reply.inSvg = writeSvg(typeset(closed, tex, color), "in");
    const hint = HINTS[plain.trim().toLowerCase()];
    if (hint) { reply.error = hint; return console.log(JSON.stringify(reply)); }
    const qexpr = plainToQalc(plain);
    const [q, bad] = await Promise.all([qalc(qexpr), unknownWord(qexpr)]);
    if (req.id !== latest) return;    // a newer request is on its way
    Object.assign(reply, q);
    if (q.ok && bad) {
        reply.ok = false;
        reply.error = `Unknown word: ${bad}`;
    } else if (q.ok) {
        // An answer that's just the question back (e.g. a bare unknown word) isn't one.
        if (q.result.replace(/\s/g, "") === expr.replace(/\s/g, "") && !/\d/.test(expr)) {
            reply.ok = false;
            reply.error = "";
        } else {
            // Several solutions ("x = 2 or x = -2"): one per line.
            let parts = q.result.split(/\s+or\s+|\s*\|\|\s*/).filter(Boolean);
            // A long list ([1, 8, 9, ...], e.g. rand(10, 10)): wrap it over
            // several lines (same count per line) instead of one long row.
            const vec = /^\[([^\[\];]*)\]$/.exec(q.result);
            if (vec && q.result.length > 40) {
                const els = vec[1].split(/,\s*/);
                // Same count on every line, sized by the longest element.
                const per = Math.max(1, Math.floor(48 / (Math.max(...els.map(e => e.length)) + 2)));
                const lines = [];
                for (let i = 0; i < els.length; i += per) lines.push(els.slice(i, i + per));
                // A thin space instead of the bracket keeps later lines lined up.
                parts = lines.map((l, i) => (i === 0 ? "[" : "\\ ") + l.join(", ")
                                              + (i === lines.length - 1 ? "]" : ","));
            }
            reply.outSvg = writeSvg(stackSvgs(parts.map(p => typeset(resultToAscii(p), false, color)), 6), "out");
            // An answer that's an equation itself: no leading "=" before it.
            reply.equation = /[=≈<>≤≥]/.test(q.result);
        }
    }
    console.log(JSON.stringify(reply));
});
