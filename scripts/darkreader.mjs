// Prepares the Dark Reader engine (MIT) for BrowserA: node scripts/darkreader.mjs <package dir> <config dir>
// - the page helper (style sheet / shadow DOM watcher) becomes its own file for the page's world,
//   so it also works on sites whose security policy forbids inline scripts
// - the engine asks for it with an event instead of inserting a <script>
import fs from 'fs';
import { execFileSync } from 'child_process';
const [pkg, cfg] = process.argv.slice(2), out = 'BrowserA/Scripts/';
let s = fs.readFileSync(pkg + '/darkreader.js', 'utf8');
const a = s.indexOf('    function injectProxy(');
let d = 0, e = s.indexOf(') {', a) + 2;
for (let i = e; ; i++) { if (s[i] === '{') d++; else if (s[i] === '}' && --d === 0) { e = i + 1; break; } }
const helper = s.slice(a, e);
s = s.slice(0, a) + '    function injectProxy() {}' + s.slice(e);
const p = s.indexOf('const proxyScript = createOrUpdateScript("darkreader--proxy");');
const q = s.indexOf('proxyScript.remove();', p);
if (a < 0 || p < 0 || q < 0) throw new Error('Dark Reader changed – check this script');
s = s.slice(0, p) + 'document.dispatchEvent(new CustomEvent("ba-dark-helper"));' + s.slice(q + 21);
fs.writeFileSync('/tmp/dr1.js', '(function(){ if (window.__baDR) return; window.__baDR = 1; var exports, module, define;\n' + s.replace(/\}\)\(this,/, '})(window,') + '\n})();');
fs.writeFileSync('/tmp/dr2.js', `(function(){\n${helper}\nvar on = 0; document.addEventListener("ba-dark-helper", function(){ if (!on++) injectProxy(true, true); });\n})();`);
for (const [i, o] of [['/tmp/dr1.js', 'darkreader.js'], ['/tmp/dr2.js', 'darkhelper.js']])
  execFileSync('npx', ['--yes', 'esbuild@0.25.0', i, '--minify', '--target=safari17', '--outfile=' + out + o, '--allow-overwrite', '--log-level=error'], { stdio: 'inherit' });
fs.copyFileSync(cfg + '/dynamic-theme-fixes.config', out + 'darkfixes.txt');
fs.copyFileSync(cfg + '/dark-sites.config', out + 'darksites.txt');
fs.copyFileSync(pkg + '/LICENSE', out + 'darkreader-license.txt');
