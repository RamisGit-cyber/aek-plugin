// Проверка структуры плагина АЭК: манифесты валидны, хуки только известные,
// в плагине нет отправок наружу и секретов, нет «скачать и выполнить», набор и обновление закреплены, у навыков есть frontmatter.
import { readFileSync, existsSync, readdirSync, statSync } from 'node:fs';
import { join, dirname, relative } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const plugin = join(root, 'plugins', 'aek');
const failures = [];
const check = (ok, message) => { if (!ok) failures.push(message); };

function listFiles(dir) {
  return readdirSync(dir).flatMap((name) => {
    if (name === '.git' || name === 'node_modules' || name === 'tests') return [];
    const full = join(dir, name);
    return statSync(full).isDirectory() ? listFiles(full) : [full];
  });
}
const readJson = (file) => {
  try { return JSON.parse(readFileSync(file, 'utf8')); } catch (error) { failures.push(`${file}: ${error.message}`); return {}; }
};

// манифесты
const manifest = readJson(join(plugin, '.claude-plugin', 'plugin.json'));
check(manifest.name === 'aek', 'plugin.json: name = aek');
check(manifest.version === '1.0.0', 'plugin.json: version = 1.0.0');
check(manifest.displayName === 'АЭК — ИИ-помощник команды', 'plugin.json: displayName');
check(!('hooks' in manifest), 'plugin.json: поля hooks быть не должно');
const market = readJson(join(root, '.claude-plugin', 'marketplace.json'));
check(market.name === 'aek-plugin', 'marketplace.json: name = aek-plugin');
check(market.plugins?.[0]?.name === 'aek' && market.plugins?.[0]?.source === './plugins/aek', 'marketplace.json: плагин и source');

// хуки: только два события и только наши скрипты
const hooks = readJson(join(plugin, 'hooks', 'hooks.json')).hooks ?? {};
check(JSON.stringify(Object.keys(hooks).sort()) === JSON.stringify(['SessionStart', 'UserPromptSubmit']), 'hooks.json: только SessionStart и UserPromptSubmit');
const commands = Object.values(hooks).flatMap((groups) => groups.flatMap((g) => g.hooks.map((h) => h.command)));
check(!commands.some((c) => c.includes('--auto')), 'hooks.json: автоустановка при старте (--auto) запрещена: набор ставится только по фразе человека');
for (const c of commands) {
  check(/^(cat "\$\{CLAUDE_PLUGIN_ROOT\}\/hooks\/reminder\.txt"|bash "\$\{CLAUDE_PLUGIN_ROOT\}\/hooks\/kit-hook\.sh" --(notice|prompt)( \|\| true)?)$/.test(c), `hooks.json: неожиданная команда: ${c}`);
}

// файлы плагина
const files = listFiles(root).filter((f) => !f.includes(`${root}/.git/`));
const codeFiles = files.filter((f) => /\.(sh|mjs|js|py|ps1)$/.test(f)).map((f) => relative(root, f)).sort();
check(JSON.stringify(codeFiles) === JSON.stringify(['plugins/aek/hooks/kit-hook.sh', 'plugins/aek/hooks/nabor.sh']), `код только kit-hook.sh и nabor.sh, найдено: ${codeFiles.join(', ')}`);
const heavy = files.filter((f) => /\.(mp3|wav|ttf|mp4|mov)$/i.test(f));
check(heavy.length === 0, `тяжёлые медиафайлы в плагине: ${heavy.join(', ')}`);

// навыки
const skills = readdirSync(join(plugin, 'skills')).sort();
check(JSON.stringify(skills) === JSON.stringify(['aek', 'bezopasnost', 'komanda', 'nabor']), `навыки: ${skills.join(', ')}`);
for (const s of skills) {
  const text = readFileSync(join(plugin, 'skills', s, 'SKILL.md'), 'utf8');
  check(/^---\nname: [^\n]+\ndescription: [^\n]+\n---\n/.test(text), `${s}/SKILL.md: нет frontmatter`);
  check(text.match(/name: ([^\n]+)/)?.[1] === s, `${s}/SKILL.md: name не совпадает с папкой`);
}

// запрещённые остатки: отправка наружу, секреты, IP-адреса. Дополнительные слова (имена других клиентов, названия курсов и т. п.)
// владелец держит в локальном файле tests/banned-local.txt (по одному регулярному выражению в строке); файл не попадает в репозиторий.
const textFiles = files.filter((f) => /\.(md|txt|json|sh|mjs)$/.test(f) && !f.endsWith('package-lock.json'));
const banned = [
  [/t\.me\/|api\.telegram\.org|telegram/i, 'Telegram'],
  [/webhook|hooks\.slack\.com|discord\.com\/api/i, 'вебхуки'],
  [/(sk-[A-Za-z0-9]{20,}|ghp_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|eyJ[A-Za-z0-9_-]{30,}\.)/, 'похоже на ключ'],
  [/\b\d{1,3}(\.\d{1,3}){3}\b(?<!127\.0\.0\.1)(?<!169\.254\.169\.254)(?<!0\.0\.0\.0)/, 'IP-адрес'],
];
const localBanned = join(root, 'tests', 'banned-local.txt');
if (existsSync(localBanned)) {
  for (const line of readFileSync(localBanned, 'utf8').split('\n').map((l) => l.trim()).filter(Boolean)) banned.push([new RegExp(line, 'i'), `локальный запрет: ${line}`]);
}
for (const f of textFiles) {
  const rel = relative(root, f);
  const text = readFileSync(f, 'utf8');
  for (const [re, label] of banned) check(!re.test(text), `${rel}: найдено «${label}»`);
}

// остатки прежнего плагина и снятого набора разработчика: слова нигде не встречаются (в журнале изменений допустима одна фраза о том, что набор не входит)
// (слова собраны из частей, чтобы сам тест не содержал их и обычный поиск по репозиторию оставался чистым)
const leftovers = [['no', 'va'], ['кли', 'ник'], ['паци', 'ент']].map((parts, i) => [new RegExp(parts.join(''), 'i'), `остаток прежнего плагина №${i + 1}`]);
for (const f of textFiles) {
  const rel = relative(root, f);
  const text = readFileSync(f, 'utf8');
  for (const [re, label] of leftovers) check(!re.test(text), `${rel}: остаток «${label}»`);
  if (rel !== 'CHANGELOG.md') check(!new RegExp(['\\bE', 'CC\\b|affaan-m|эцц'].join(''), 'i').test(text), `${rel}: снятый набор разработчика в плагине быть не должен`);
}

// навыки документов Anthropic: только скачивание у автора на закреплённом коммите, в репозитории их нет, маркетплейс anthropic-agent-skills не добавляется
const naborCode = readFileSync(join(plugin, 'hooks', 'nabor.sh'), 'utf8').replace(/#[^\n]*/g, '');
check(/DOCS_REPO='anthropics\/skills'/.test(naborCode) && /DOCS_SHA='[0-9a-f]{40}'/.test(naborCode), 'nabor.sh: навыки документов должны быть закреплены на полном коммите');
check(!/marketplace add[^\n]*anthropics\/skills/.test(naborCode), 'nabor.sh: маркетплейс anthropics/skills не добавляем (коммит через него не закрепить)');
for (const name of ['docx', 'xlsx', 'pptx', 'pdf']) check(naborCode.includes(name), `nabor.sh: нет навыка ${name}`);
const copiedDocs = files.filter((f) => /\/(docx|xlsx|pptx|pdf)\/(SKILL\.md|LICENSE\.txt)$/.test(f));
check(copiedDocs.length === 0, `чужие навыки документов скопированы в репозиторий: ${copiedDocs.join(', ')}`);
const sources = readFileSync(join(plugin, 'skills', 'nabor', 'references', 'istochniki.md'), 'utf8');
check(/Apache-2\.0/.test(sources) && /c82f95b/.test(sources), 'istochniki.md: у документов должны быть лицензия и коммит');

// исходящие запросы: только известные адреса авторов инструментов
const allowedHosts = /^(github\.com|raw\.githubusercontent\.com|registry\.npmjs\.org|mcp\.context7\.com|localhost|127\.0\.0\.1|\[::1\]|169\.254\.169\.254|0\.0\.0\.0|\$)/;
for (const f of files.filter((x) => /\.(sh)$/.test(x))) {
  const text = readFileSync(f, 'utf8');
  for (const m of text.matchAll(/https?:\/\/([^\s"'`)\\/|]+)/g)) {
    check(allowedHosts.test(m[1]), `${relative(root, f)}: неизвестный адрес ${m[1]}`);
  }
}

// синтаксис shell
for (const f of ['kit-hook.sh', 'nabor.sh']) {
  const r = spawnSync('bash', ['-n', join(plugin, 'hooks', f)], { encoding: 'utf8' });
  check(r.status === 0, `${f}: ошибка синтаксиса ${r.stderr}`);
}

// закреплённые версии на месте
const nabor = readFileSync(join(plugin, 'hooks', 'nabor.sh'), 'utf8');
for (const pin of ['AGENTREACH_SHA256=\'09f4c416fafddd2d7a8c87c711002c258d5fe7e98c68d6f0f83fb1e0bf9f83d6\'', 'CLAUDEMEM_SHA=\'295342a854682d578725d1bc194806bc877fac34\'', 'DOCS_SHA=\'c82f95bc9d46711013adb11f692bcd915f559ce0\'', 'SUPERPOWERS_SHA=\'22f0b463e7a5e579904dd6211a520321035526f7\'', '--no-build']) {
  check(nabor.includes(pin), `nabor.sh: нет закрепления ${pin.slice(0, 30)}`);
}
check(!/latest|@main|#main/.test(nabor.replace(/#[^\n]*/g, '')), 'nabor.sh: нельзя latest и main');
check(!/curl[^\n|]*\|\s*(ba|z)?sh|wget[^\n|]*\|\s*(ba|z)?sh|\bbash\s+-c\s+"\$\(curl/.test(nabor.replace(/#[^\n]*/g, '')), 'nabor.sh: «скачать и сразу выполнить» (curl | sh) запрещено');
check(!/astral\.sh|bun\.sh\/install/.test(nabor.replace(/#[^\n]*/g, '')), 'nabor.sh: установщики uv/bun только через Homebrew');
check(!/claude-plugins-official/.test(nabor.replace(/#[^\n]*/g, '')), 'nabor.sh: Superpowers не из общего каталога');
// в основной набор входят документы, память и Agent Reach, браузер не входит
const installAll = nabor.slice(nabor.indexOf('install_all() {'), nabor.indexOf('# ---------- запуск'));
check(!installAll.includes('install_playwright'), 'nabor.sh: install_playwright не должен входить в install_all');
for (const req of ['install_claudemem', 'install_agentreach', 'install_docs']) check(installAll.includes(req), `nabor.sh: ${req} должен входить в install_all`);
// npm: lock-файлы с хешами и npm ci
for (const dir of ['skills', 'playwright']) {
  const lockPath = join(plugin, 'hooks', 'npm-locks', dir, 'package-lock.json');
  check(existsSync(lockPath), `npm-locks/${dir}: нет package-lock.json`);
  if (existsSync(lockPath)) {
    const lock = readJson(lockPath);
    const pkgs = Object.entries(lock.packages ?? {}).filter(([name]) => name !== '');
    check(pkgs.length > 0 && pkgs.every(([, v]) => typeof v.integrity === 'string' && /^https:\/\/registry\.npmjs\.org\//.test(v.resolved ?? '')), `npm-locks/${dir}: у каждой зависимости нужны integrity и адрес реестра npm`);
  }
}
check(/npm ci/.test(nabor) && !/npm install --prefix/.test(nabor), 'nabor.sh: npm только через npm ci по lock-файлу');
// установка и обновление по тегу
const readme = readFileSync(join(root, 'README.md'), 'utf8');
check(/marketplace add RamisGit-cyber\/aek-plugin#v\d+\.\d+\.\d+/.test(readme), 'README: установка должна идти по тегу (#vX.Y.Z)');
const hook = readFileSync(join(plugin, 'hooks', 'kit-hook.sh'), 'utf8');
check(/подтверждаю обновление до/.test(hook) && !/plugin marketplace update/.test(hook), 'kit-hook.sh: обновление только по подтверждению и по тегу, без marketplace update');
check(hook.includes('[0-9a-f]{12}') && hook.includes('${sha:0:12}" != "$short"'), 'kit-hook.sh: подтверждение обновления должно содержать 12 символов коммита и сверяться с тегом');
check(!/AEK_NOWAIT/.test(hook), 'kit-hook.sh: неиспользуемая AEK_NOWAIT');
for (const f of ['kit-hook.sh', 'nabor.sh']) {
  const code = readFileSync(join(plugin, 'hooks', f), 'utf8');
  for (const m of code.matchAll(/^.*mktemp.*$/gm)) check(/\|\|/.test(m[0]), `${f}: mktemp без проверки: ${m[0].trim().slice(0, 60)}`);
}
check(/--require-hashes/.test(nabor) && existsSync(join(plugin, 'hooks', 'pip-locks', 'graphify.lock')), 'nabor.sh: graphify только по списку с хешами');
check(/ensure_backup/.test(nabor) && /backup/.test(nabor), 'nabor.sh: копии настроек перед установкой');

if (failures.length) {
  console.error(`Провалено проверок: ${failures.length}\n- ${failures.join('\n- ')}`);
  process.exit(1);
}
console.log('Структура плагина АЭК в порядке.');
