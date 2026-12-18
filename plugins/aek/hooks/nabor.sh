#!/usr/bin/env bash
# АЭК: набор инструментов команды (Mac и Linux).
# Использование:
#   nabor.sh check                     проверка всех инструментов набора (только читает)
#   nabor.sh install-all               поставить основной набор (запускается только после фразы человека «поставь набор»)
#   nabor.sh install <имя>             поставить один инструмент: find-skills humanizer context7 superpowers
#                                      impeccable emil-design-eng apple-design security-audit graphify
#                                      claude-mem agent-reach documents (Word, Excel, PowerPoint, PDF)
#                                      и один по отдельной просьбе (НЕ входит в набор): playwright
#   nabor.sh deps <uv|bun>             поставить программу-помощник через Homebrew (без Homebrew: ручная инструкция, никаких curl | bash)
#   nabor.sh claude-path               путь к программе claude (для хука)
# Чужой код в плагине не лежит: всё ставится из первоисточников по закреплённым коммитам и версиям.
# Телеметрия выключена. Файлы и проекты команды никуда не отправляются: инструменты только скачиваются у их авторов.
# Коды выхода: 0 всё хорошо, 1 что-то не поставилось, 2 ждёт программу (uv, bun, git, Node.js).
set -u
umask 077
[ -n "${HOME:-}" ] && [ -d "$HOME" ] || { echo "нет домашней папки"; exit 3; }

export DISABLE_TELEMETRY=1 DO_NOT_TRACK=1 NPM_CONFIG_UPDATE_NOTIFIER=false
# свои папки в конец: файл с именем git или node в них не должен перехватывать системные программы
export PATH="$PATH:$HOME/.local/bin:$HOME/.bun/bin:/opt/homebrew/bin:/usr/local/bin"
export GIT_TERMINAL_PROMPT=0   # git никогда не ждёт логин с клавиатуры

# ---------- закреплённые версии (проверены 15.12.2026) ----------
FINDSKILLS_REPO='vercel-labs/skills';         FINDSKILLS_SHA='71e158fd4abf3aa2f1c9d51d06e83d74a1cfa862'   # MIT
HUMANIZER_REPO='blader/humanizer';            HUMANIZER_SHA='b48c832f0f809c1b5658edbb838c2521b72f2413'   # тег v4.0.0, MIT
EMIL_REPO='emilkowalski/skills';              EMIL_SHA='f1090bec277140d02ed202440185ad9d02ac1490'        # MIT
IMPECCABLE_REPO='pbakaus/impeccable';         IMPECCABLE_SHA='9fadc41729c38fd47d7ae622b501558653f9d2e9'   # v4.8.0, Apache-2.0, только навык, без хуков
AUDIT_REPO='cloudflare/security-audit-skill'; AUDIT_SHA='c1c8a8c1471069fb0e188eeaff69b8e8db6564a8'       # MIT
GRAPHIFY_PKG='graphifyy==0.9.127';            GRAPHIFY_PYTHON='3.13'                                     # Apache-2.0 (Graphify-Labs/graphify)
AGENTREACH_URL='https://github.com/Panniantong/Agent-Reach/releases/download/v1.6.2/agent_reach-1.6.2-py3-none-any.whl'  # MIT, релиз v1.6.2: готовая сборка (wheel), не исходники
AGENTREACH_SHA256='09f4c416fafddd2d7a8c87c711002c258d5fe7e98c68d6f0f83fb1e0bf9f83d6'
# Навыки документов Word, Excel, PowerPoint, PDF (docx xlsx pptx pdf) от Anthropic: ставятся с источника автора на закреплённом коммите.
# Лицензия этих четырёх навыков на закреплённом коммите: Apache-2.0 (с 06.11.2026; раньше была своя, source-available). Тексты навыков в плагине не хранятся.
# Маркетплейс anthropic-agent-skills не используем: у Claude Code имя зарезервировано под ветку или тег, закрепить коммит через него нельзя.
DOCS_REPO='anthropics/skills';                DOCS_SHA='c82f95bc9d46711013adb11f692bcd915f559ce0'        # main на 18.12.2026; папки skills/docx, xlsx, pptx, pdf
# npm-пакеты (skills 1.10.1, @playwright/mcp 0.0.86) закреплены вместе с хешами всех зависимостей: hooks/npm-locks/*/package-lock.json
CONTEXT7_URL='https://mcp.context7.com/mcp'                                                              # MIT (upstash/context7), удалённый сервис
# плагины из маркетплейсов: версия закреплена тегом и сверена по коммиту
SUPERPOWERS_SPEC='obra/superpowers#v7.0.2'; SUPERPOWERS_MARKET='superpowers-dev'; SUPERPOWERS_SHA='22f0b463e7a5e579904dd6211a520321035526f7'; SUPERPOWERS_VER='7.0.2'   # MIT; тег v7.0.2
CLAUDEMEM_SPEC='thedotmack/claude-mem#v17.3.2'; CLAUDEMEM_MARKET='thedotmack'; CLAUDEMEM_SHA='295342a854682d578725d1bc194806bc877fac34'; CLAUDEMEM_VER='17.3.2'   # Apache-2.0

NABOR_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)"
AEK_DIR="$HOME/.aek"
MCP_DIR="$AEK_DIR/mcp"
TOOLS_DIR="$AEK_DIR/tools"   # сюда один раз ставится установщик навыков skills (без скриптов установки)
FREEZE_DATE='2026-12-15T00:00:00Z'      # uv не берёт версии зависимостей новее даты проверки
mkdir -p "$AEK_DIR" 2>/dev/null
INSTALL_LOG="$AEK_DIR/install-steps.log"   # подробный журнал шагов установки: команды не глушим
WORK="$(mktemp -d "${TMPDIR:-/tmp}/aek.XXXXXX")" || { echo "нет временной папки"; exit 3; }
trap 'rm -rf -- "$WORK"' EXIT   # только своя временная папка

FAILS=0
WAITS=0
ok()   { echo "уже стоит: $1"; }
done_() { echo "поставил: $1"; }
fail() { echo "НЕ ПОСТАВИЛОСЬ: $1 ($2)"; FAILS=$((FAILS+1)); }
wait_for() { echo "ЖДЁТ: $1 ($2)"; WAITS=$((WAITS+1)); }

# ---------- проверки состояния ----------
has_skill() { [ -f "$HOME/.claude/skills/$1/SKILL.md" ] || compgen -G "$HOME/.claude/skills/synced/*/$1/SKILL.md" >/dev/null; }

# Команда с ограничением по времени и без ввода с клавиатуры (stdin из /dev/null). На Mac нет timeout: берём gtimeout или perl.
run_to() {  # run_to <секунд> <команда...>
  local secs="$1"; shift
  if command -v timeout >/dev/null 2>&1; then timeout -k 3 "$secs" "$@" </dev/null
  elif command -v gtimeout >/dev/null 2>&1; then gtimeout -k 3 "$secs" "$@" </dev/null
  elif command -v perl >/dev/null 2>&1; then perl -e 'alarm shift; exec @ARGV or exit 127' "$secs" "$@" </dev/null
  else "$@" </dev/null; fi
}
step() { echo "шаг: $*"; }

# Кандидат должен быть консольной программой Claude Code. Десктопное приложение (…/MacOS/Claude) не запускаем никогда:
# на Mac файловая система не различает регистр, поэтому «claude» и «Claude» там один и тот же файл.
claude_candidate_ok() {
  local c="$1" low real
  case "$c" in (/*) ;; (*) return 1 ;; esac            # только абсолютный путь (пустой элемент PATH или «.» не годятся)
  case "$c" in (*/../*|*/..) return 1 ;; esac
  [ -f "$c" ] && [ -x "$c" ] || return 1
  real="$(perl -MCwd=abs_path -e 'print abs_path(shift)' "$c" 2>/dev/null)"; [ -n "$real" ] || real="$c"
  for low in "$c" "$real"; do                              # проверяем и сам путь, и то, куда он ведёт (симлинк на десктопное приложение)
    low="$(printf '%s' "$low" | tr '[:upper:]' '[:lower:]')"
    case "$low" in
      (/applications/claude.app/*) return 1 ;;
      (*/contents/macos/claude) case "$low" in (*/claude-code/*) ;; (*) return 1 ;; esac ;;
    esac
  done
  run_to 10 "$c" --version 2>/dev/null | grep -q "Claude Code"
}

find_claude() {
  local cache="$WORK/claude-path" c base f v
  if [ -s "$cache" ]; then cat "$cache"; return 0; fi
  local -a list=()
  command -v claude >/dev/null 2>&1 && list+=("$(command -v claude)")
  list+=("${CLAUDE_CODE_EXECPATH:-}" "$HOME/.local/bin/claude" "/opt/homebrew/bin/claude" "/usr/local/bin/claude")
  # Mac, Claude Desktop: claude-code/<версия>/<хеш>/claude.app/Contents/MacOS/claude (новые версии первыми)
  base="$HOME/Library/Application Support/Claude/claude-code"
  while IFS= read -r c; do [ -n "$c" ] && list+=("$c"); done < <(
    for f in "$base"/*/*/claude.app/Contents/MacOS/claude "$base"/*/claude; do
      [ -e "$f" ] || continue
      v="${f#"$base"/}"; v="${v%%/*}"
      printf '%s %s\n' "$(printf '%s' "$v" | awk -F. '{printf "%06d%06d%06d", $1, $2, $3}')" "$f"
    done | sort -r | sed 's/^[0-9]* //')
  for c in "${list[@]}"; do
    if claude_candidate_ok "$c"; then printf '%s\n' "$c" > "$cache"; cat "$cache"; return 0; fi
  done
  return 1
}

mcp_names() {
  command -v node >/dev/null 2>&1 || return 0
  node -e '
    try {
      const c = JSON.parse(require("fs").readFileSync(process.env.HOME + "/.claude.json", "utf8"));
      const names = new Set(Object.keys(c.mcpServers || {}));
      for (const p of Object.values(c.projects || {})) Object.keys(p.mcpServers || {}).forEach((n) => names.add(n));
      console.log([...names].join("\n"));
    } catch (e) {}
  ' 2>/dev/null
}
has_mcp() { mcp_names | grep -qx "$1"; }

has_plugin() {  # has_plugin <имя> [маркетплейс]
  local cl; cl="$(find_claude)" || return 1
  run_to 20 "$cl" plugin list --json 2>/dev/null | grep -q "\"id\": \"$1@${2:-}"
}

# Защита: установщики навыков, graphify и Agent Reach не должны менять настройки человека.
# Перед установкой копируем ~/.claude/settings.json, ~/.claude/CLAUDE.md и ~/.claude.json в ~/.aek/backup/<дата>/,
# после каждого установщика сверяем хеши и при расхождении говорим, где копия.
# Плагины (Superpowers, claude-mem) по своей природе записывают себя в enabledPlugins, для них защита не ставится.
# ~/.claude.json приложение Claude переписывает само (история, статистика), поэтому в нём сверяем только список подключённых инструментов (mcpServers).
BACKUP_DIR=''
ensure_backup() {  # вызывать не из подпроцесса $(...), иначе BACKUP_DIR потеряется
  [ -n "$BACKUP_DIR" ] && return 0
  local d="$AEK_DIR/backup/$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$d" 2>/dev/null && chmod 700 "$d" 2>/dev/null || return 0
  [ -f "$HOME/.claude/settings.json" ] && cp -p "$HOME/.claude/settings.json" "$d/settings.json" 2>/dev/null
  [ -f "$HOME/.claude/CLAUDE.md" ] && cp -p "$HOME/.claude/CLAUDE.md" "$d/CLAUDE.md" 2>/dev/null
  [ -f "$HOME/.claude.json" ] && cp -p "$HOME/.claude.json" "$d/claude.json" 2>/dev/null
  BACKUP_DIR="$d"
}
file_sha() { if [ -f "$1" ]; then (sha256sum "$1" 2>/dev/null || shasum -a 256 "$1") | cut -d' ' -f1; else echo none; fi; }
mcp_sha() {
  command -v node >/dev/null 2>&1 || { echo none; return 0; }
  node -e '
    try {
      const fs = require("fs");
      const c = JSON.parse(fs.readFileSync(process.env.HOME + "/.claude.json", "utf8"));
      const o = { m: c.mcpServers || {}, p: Object.fromEntries(Object.entries(c.projects || {}).map(([k, v]) => [k, (v && v.mcpServers) || {}])) };
      console.log(require("crypto").createHash("sha256").update(JSON.stringify(o)).digest("hex"));
    } catch (e) { console.log("none"); }
  ' 2>/dev/null
}
settings_hash() { echo "$(file_sha "$HOME/.claude/settings.json")|$(file_sha "$HOME/.claude/CLAUDE.md")|$(mcp_sha)"; }
settings_guard() {  # settings_guard <имя> <хеш до>
  local now before="$2" bs bm bc ns nm nc where
  now="$(settings_hash)"; [ "$now" = "$before" ] && return 0
  IFS='|' read -r bs bc bm <<<"$before"; IFS='|' read -r ns nc nm <<<"$now"
  where="${BACKUP_DIR:-копии нет}"
  if [ "$bs" != "$ns" ]; then fail "$1" "установщик изменил ~/.claude/settings.json: копия до установки лежит в $where; сообщи тому, кто ведёт обучение, и ничего больше не ставь"; fi
  if [ "$bm" != "$nm" ]; then fail "$1" "установщик изменил список подключённых инструментов в ~/.claude.json: копия до установки лежит в $where; сообщи тому, кто ведёт обучение"; fi
  if [ "$bc" != "$nc" ]; then
    if [ "$1" = graphify ]; then echo "заметка: graphify дописал раздел в ~/.claude/CLAUDE.md (так устроен его установщик); копия до установки: $where"
    else fail "$1" "установщик изменил ~/.claude/CLAUDE.md: копия до установки лежит в $where"; fi
  fi
}

node_fresh() {  # skills CLI требует Node 22.20+
  command -v node >/dev/null 2>&1 || return 1
  local v major minor; v="$(node -v | sed 's/^v//')"; major="${v%%.*}"; minor="$(echo "$v" | cut -d. -f2)"
  [ "$major" -gt 22 ] || { [ "$major" -eq 22 ] && [ "$minor" -ge 20 ]; }
}

# Программы, поставленные через uv, лежат в ~/.local/bin: вызываем их по полному пути, чтобы старая копия в другом месте PATH не подменила нашу.
UV_BIN="$HOME/.local/bin"
graphify_ready()    { has_skill graphify && [ -x "$UV_BIN/graphify" ] && "$UV_BIN/graphify" --version >/dev/null 2>&1; }
agentreach_ready()  { has_skill agent-reach && [ -x "$UV_BIN/agent-reach" ] && "$UV_BIN/agent-reach" version 2>/dev/null | grep -q '"ok": true'; }
playwright_ready()  { has_mcp playwright || has_plugin playwright; }
context7_ready()    { has_mcp context7 || has_plugin context7; }
humanizer_ready()   { has_skill humanizer || has_plugin humanizer; }
superpowers_ready() { [ "$(plugin_version superpowers "$SUPERPOWERS_MARKET")" = "$SUPERPOWERS_VER" ] && market_at "$SUPERPOWERS_MARKET" "$SUPERPOWERS_SHA"; }

optional() {  # optional <имя> <функция-проверка>: ставится только по отдельной просьбе
  local name="$1"; shift
  if "$@"; then echo "ok|$name"; else echo "опц|$name"; fi
}

line() {  # line <имя> <функция-проверка> [аргументы]
  local name="$1"; shift
  if "$@"; then echo "ok|$name"; else echo "нет|$name"; fi
}

# ---------- скачивание строго на закреплённом коммите ----------
git_pinned() {  # git_pinned <репозиторий> <sha> <папка> ; 0 только если HEAD == sha и нет посторонних символических ссылок
  local repo="$1" sha="$2" dir="$3"
  command -v git >/dev/null 2>&1 || return 1
  git clone -q --no-recurse-submodules -c protocol.file.allow=never "https://github.com/$repo.git" "$dir" >>"$INSTALL_LOG" 2>&1 || return 1
  git -C "$dir" checkout -q "$sha" >>"$INSTALL_LOG" 2>&1 || return 1
  [ "$(git -C "$dir" rev-parse HEAD)" = "$sha" ] || return 1
  # Разрешены только CLAUDE.md и GEMINI.md в корне, если они ведут на AGENTS.md (так у greensock/gsap-skills).
  # Шаблоны case со скобкой слева: bash 3.2 на Mac иначе ломается на case внутри подстановки.
  local bad
  bad="$(find "$dir" -path "$dir/.git" -prune -o -type l -print | while read -r link; do
    case "$link" in ("$dir/CLAUDE.md"|"$dir/GEMINI.md") [ "$(readlink "$link")" = "AGENTS.md" ] || echo "$link" ;; (*) echo "$link" ;; esac
  done | head -1)"
  [ -z "$bad" ] || return 1
  return 0
}

SKILLS_BIN="$TOOLS_DIR/node_modules/.bin/skills"
need_skills_cli() {
  command -v git >/dev/null 2>&1 || { wait_for git "нужен Git, см. раздел «Git и Node.js» навыка nabor"; return 1; }
  node_fresh || { wait_for "Node.js 22.20+" "нужен для установки навыков, см. раздел «Git и Node.js» навыка nabor"; return 1; }
  if [ ! -x "$SKILLS_BIN" ]; then
    mkdir -p "$TOOLS_DIR"
    # npm ci ставит строго по package-lock.json: версии и хеши (integrity) всех зависимостей закреплены в плагине
    cp "$NABOR_DIR/npm-locks/skills/package.json" "$NABOR_DIR/npm-locks/skills/package-lock.json" "$TOOLS_DIR/" 2>>"$INSTALL_LOG"
    (cd "$TOOLS_DIR" && npm ci --registry https://registry.npmjs.org/ --userconfig /dev/null \
      --ignore-scripts --no-audit --no-fund >>"$INSTALL_LOG" 2>&1)
  fi
  [ -x "$SKILLS_BIN" ] || { fail "установщик навыков" "npm ci по закреплённому списку"; return 1; }
  return 0
}

skill_pinned() {  # skill_pinned <repo> <sha> "<имя навыка или несколько через пробел>" <метка> ; проверка по первому имени
  local repo="$1" sha="$2" names_str="$3" label="${4:-$3}"
  local -a names
  read -r -a names <<<"$names_str"
  local name="${names[0]}"
  if has_skill "$name"; then ok "$label"; return 0; fi
  need_skills_cli || return 0
  local dir="$WORK/$name"
  git_pinned "$repo" "$sha" "$dir" || { fail "$label" "не скачалось на закреплённом коммите"; return 0; }
  local before; before="$(settings_hash)"
  "$SKILLS_BIN" add "$dir" --skill "${names[@]}" -g -a claude-code -y --copy >>"$INSTALL_LOG" 2>&1
  settings_guard "$label" "$before"
  if has_skill "$name"; then done_ "$label"; else fail "$label" "npx skills add"; fi
}

need_uv() {
  command -v uv >/dev/null 2>&1 && return 0
  wait_for uv "маленькая программа-установщик; ставится по фразе «поставь uv» или через Homebrew"
  return 1
}

# ---------- установка инструментов ----------
install_findskills() { skill_pinned "$FINDSKILLS_REPO" "$FINDSKILLS_SHA" find-skills; }
install_humanizer()  {
  if humanizer_ready; then ok humanizer; return 0; fi
  skill_pinned "$HUMANIZER_REPO" "$HUMANIZER_SHA" humanizer
}

install_graphify() {
  if graphify_ready; then ok graphify; return 0; fi
  need_uv || return 0
  local lock="$NABOR_DIR/pip-locks/graphify.lock" venv="$AEK_DIR/graphify-venv" before
  [ -f "$lock" ] || { fail graphify "нет файла pip-locks/graphify.lock"; return 0; }
  if [ -e "$UV_BIN/graphify" ] && [ ! -L "$UV_BIN/graphify" ]; then fail graphify "в $UV_BIN уже есть чужой файл graphify, не перезаписываю"; return 0; fi
  before="$(settings_hash)"
  # Зависимости закреплены хешами: --require-hashes. --no-build: только готовые сборки (wheel), без запуска сборочного кода.
  # Список с хешами собран командой uv pip compile --universal --generate-hashes (см. шапку файла).
  uv venv --clear --python "$GRAPHIFY_PYTHON" "$venv" >>"$INSTALL_LOG" 2>&1 \
    && uv pip install --python "$venv/bin/python" --require-hashes --no-build -r "$lock" >>"$INSTALL_LOG" 2>&1
  if [ -x "$venv/bin/graphify" ]; then
    mkdir -p "$UV_BIN" && ln -sf "$venv/bin/graphify" "$UV_BIN/graphify"
    "$UV_BIN/graphify" install >>"$INSTALL_LOG" 2>&1
  fi
  settings_guard graphify "$before"
  if graphify_ready; then done_ graphify; else fail graphify "uv pip install --require-hashes $GRAPHIFY_PKG; нужен Python 3.11.5–3.14, у uv свой 3.13"; fi
}

install_agentreach() {
  # Входит в основной набор с 1.1.0; отдельно ставится фразой «поставь agent reach».
  if agentreach_ready; then ok agent-reach; return 0; fi
  need_uv || return 0
  local whl="$WORK/agent_reach-1.6.2-py3-none-any.whl" got
  curl -fsSL --proto '=https' --tlsv1.2 --max-time 120 -o "$whl" "$AGENTREACH_URL" >>"$INSTALL_LOG" 2>&1 || { fail agent-reach "не скачался релиз v1.6.2"; return 0; }
  got="$( (sha256sum "$whl" 2>/dev/null || shasum -a 256 "$whl") | cut -d' ' -f1)"
  [ "$got" = "$AGENTREACH_SHA256" ] || { fail agent-reach "контрольная сумма релиза не совпала, не ставлю"; return 0; }
  local before; before="$(settings_hash)"
  # --no-build: только готовые сборки (wheel), без запуска сборочного кода (ни у самого пакета, ни у зависимостей); --exclude-newer: зависимости не новее даты проверки
  uv tool install --force --no-build --exclude-newer "$FREEZE_DATE" "$whl" >>"$INSTALL_LOG" 2>&1
  # Регистрируем только навык Agent Reach в папке навыков Claude. «agent-reach setup» (докачивает инструменты каналов без закреплённых версий)
  # не запускаем: Claude выполняет его только по просьбе человека и показывает отчёт установки.
  if [ -x "$UV_BIN/agent-reach" ]; then "$UV_BIN/agent-reach" skill link "$HOME/.claude/skills" >>"$INSTALL_LOG" 2>&1; fi
  settings_guard agent-reach "$before"
  if agentreach_ready; then done_ agent-reach; else fail agent-reach "uv tool install --no-build из релиза v1.6.2 или agent-reach skill link"; fi
}

install_playwright() {
  # НЕ входит в основной набор: ставится только по отдельной просьбе («поставь браузер»).
  if playwright_ready; then ok playwright; return 0; fi
  local cl; cl="$(find_claude)" || { fail playwright "команда claude не найдена"; return 0; }
  command -v npm >/dev/null 2>&1 || { wait_for "Node.js" "нужен npm, см. раздел «Git и Node.js» навыка nabor"; return 0; }
  mkdir -p "$MCP_DIR"
  cp "$NABOR_DIR/npm-locks/playwright/package.json" "$NABOR_DIR/npm-locks/playwright/package-lock.json" "$MCP_DIR/" 2>>"$INSTALL_LOG"
  (cd "$MCP_DIR" && npm ci --registry https://registry.npmjs.org/ --userconfig /dev/null \
    --ignore-scripts --no-audit --no-fund >>"$INSTALL_LOG" 2>&1)
  if [ -x "$MCP_DIR/node_modules/.bin/playwright-mcp" ]; then
    # --isolated: профиль браузера только в памяти (без чужих входов и cookies). --blocked-origins закрывает лишь точные совпадения
    # (другие порты, перенаправления и подмена DNS его обходят), поэтому это не защита: браузер может открыть любой адрес. Основное правило в reminder.txt.
    run_to 60 "$cl" mcp add --scope user playwright -- "$MCP_DIR/node_modules/.bin/playwright-mcp" --isolated \
      --blocked-origins "http://localhost;http://127.0.0.1;http://[::1];http://169.254.169.254;http://0.0.0.0" >>"$INSTALL_LOG" 2>&1
  fi
  if playwright_ready; then done_ playwright; else fail playwright "npm ci или claude mcp add"; fi
}

install_context7() {
  if context7_ready; then ok context7; return 0; fi
  local cl; cl="$(find_claude)" || { fail context7 "команда claude не найдена"; return 0; }
  run_to 60 "$cl" mcp add --scope user --transport http context7 "$CONTEXT7_URL" >>"$INSTALL_LOG" 2>&1
  if context7_ready; then done_ context7; else fail context7 "claude mcp add --transport http context7"; fi
}

install_superpowers() {
  if superpowers_ready; then ok superpowers; return 0; fi
  local cl; cl="$(find_claude)" || { fail superpowers "команда claude не найдена"; return 0; }
  command -v git >/dev/null 2>&1 || { wait_for git "нужен Git, см. раздел «Git и Node.js» навыка nabor"; return 0; }
  # Только из репозитория автора на закреплённом теге и коммите, не из общего каталога, который меняется.
  market_pinned "$SUPERPOWERS_SPEC" "$SUPERPOWERS_MARKET" "$SUPERPOWERS_SHA" superpowers || { fail superpowers "$MARKET_WHY"; return 0; }
  run_to 300 "$cl" plugin install "superpowers@$SUPERPOWERS_MARKET" >>"$INSTALL_LOG" 2>&1
  if superpowers_ready; then done_ "superpowers $SUPERPOWERS_VER"; else fail superpowers "claude plugin install superpowers@$SUPERPOWERS_MARKET"; fi
}

# ---------- плагины из маркетплейсов: память claude-mem ----------
plugin_version() {  # plugin_version <имя> <маркетплейс>: версия из claude plugin list или пусто
  local cl; cl="$(find_claude)" || return 0
  command -v node >/dev/null 2>&1 || return 0
  run_to 20 "$cl" plugin list --json 2>/dev/null | node -e '
    let t = ""; process.stdin.on("data", (c) => { t += c; }).on("end", () => {
      try { const d = JSON.parse(t); const l = Array.isArray(d) ? d : (d.installed || []);
        const p = l.find((x) => x.id === process.argv[1] + "@" + process.argv[2]); if (p) console.log(p.version || ""); } catch (e) {}
    });' "$1" "$2" 2>/dev/null
}
# Готово только если стоит именно закреплённая версия (тег изменяем, версию сверяем после установки)
market_at() { [ "$(git -C "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/marketplaces/$1" rev-parse HEAD 2>/dev/null)" = "$2" ]; }
claudemem_ready() { [ "$(plugin_version claude-mem "$CLAUDEMEM_MARKET")" = "$CLAUDEMEM_VER" ] && market_at "$CLAUDEMEM_MARKET" "$CLAUDEMEM_SHA"; }

need_bun() {
  command -v bun >/dev/null 2>&1 && return 0
  [ -x "$HOME/.bun/bin/bun" ] && return 0
  wait_for bun "программа, на которой работает память claude-mem; ставится по фразе «поставь bun» или через Homebrew"
  return 1
}

# Маркетплейс на закреплённом теге. Стоит с другой версии (например с main) и это тот же репозиторий: убираем и добавляем заново.
# После добавления проверяем: коммит совпал, рабочая копия не изменена, источник тот же,
# плагин внутри маркетплейса берётся из его же папки (./...), а не с чужого адреса.
# Не прошло: убираем только то, что добавили сами. Причина неудачи остаётся в MARKET_WHY.
market_origin_ok() {  # market_origin_ok <папка> <владелец/репозиторий>
  git -C "$1" remote get-url origin 2>/dev/null | grep -qiE "^(https://|ssh://git@|git@)github\.com[:/]$2(\.git)?/?$"
}
MARKET_WHY=''
market_pinned() {  # market_pinned <spec> <имя маркетплейса> <sha> <имя плагина>
  MARKET_WHY=''
  local cl; cl="$(find_claude)" || return 1
  local dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/marketplaces/$2" repo="${1%%#*}" existed=0 removed=0 added=0 listing
  if ! listing="$(run_to 20 "$cl" plugin marketplace list 2>/dev/null)"; then
    MARKET_WHY="не смог прочитать список каталогов Claude, ничего не менял; повтори позже"; return 1
  fi
  printf '%s\n' "$listing" | grep -qE "❯ $2\$" && existed=1
  if [ "$existed" -eq 1 ] && [ "$(git -C "$dir" rev-parse HEAD 2>/dev/null)" != "$3" ]; then
    market_origin_ok "$dir" "$repo" || { MARKET_WHY="каталог $2 уже добавлен из другого источника, не трогаю; сообщи тренеру"; return 1; }
    step "каталог $2 стоит не на закреплённой версии, заменяю (плагин переустановится; папку ~/.claude-mem не трогаю)"
    run_to 60 "$cl" plugin marketplace remove "$2" >>"$INSTALL_LOG" 2>&1
    removed=1; existed=0
  fi
  if [ "$existed" -eq 0 ]; then
    step "добавляю каталог $1 (до 3 минут)"
    run_to 180 "$cl" plugin marketplace add "$1" >>"$INSTALL_LOG" 2>&1
    added=1
  fi
  if [ "$(git -C "$dir" rev-parse HEAD 2>/dev/null)" = "$3" ] \
     && [ -z "$(git -C "$dir" status --porcelain 2>/dev/null)" ] \
     && market_origin_ok "$dir" "$repo" \
     && node -e '
       const fs = require("fs");
       const j = JSON.parse(fs.readFileSync(process.argv[1] + "/.claude-plugin/marketplace.json", "utf8"));
       const p = (j.plugins || []).find((x) => x.name === process.argv[2]);
       process.exit(p && typeof p.source === "string" && p.source.startsWith("./") ? 0 : 1);
     ' "$dir" "$4" 2>/dev/null; then
    return 0
  fi
  [ "$added" -eq 1 ] && run_to 60 "$cl" plugin marketplace remove "$2" >>"$INSTALL_LOG" 2>&1
  if [ "$removed" -eq 1 ]; then
    MARKET_WHY="старый каталог $2 убран, а новый не встал: проверь интернет и повтори «поставь набор»"
  else
    MARKET_WHY="не скачался закреплённый тег или коммит не совпал"
  fi
  return 1
}

# Автообновление claude-mem выключаем (иначе он уходит с закреплённой версии), телеметрию выключаем.
# Файлы пишем только если решения человека там ещё нет.
claudemem_config() {
  node -e '
    const fs = require("fs"), crypto = require("crypto");
    const dir = require("os").homedir() + "/.claude-mem";
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
    const sf = dir + "/settings.json";
    let s = {};
    if (fs.existsSync(sf)) { try { s = JSON.parse(fs.readFileSync(sf, "utf8")); } catch (e) { process.exit(3); } }
    const target = s.env && typeof s.env === "object" ? s.env : s;
    if (target.CLAUDE_MEM_AUTO_UPDATE === undefined) target.CLAUDE_MEM_AUTO_UPDATE = "false";
    fs.writeFileSync(sf, JSON.stringify(s, null, 2) + "\n", { mode: 0o600 });
    const tf = dir + "/telemetry.json";
    if (!fs.existsSync(tf)) fs.writeFileSync(tf, JSON.stringify({ enabled: false, installId: crypto.randomUUID(), decidedAt: new Date().toISOString() }, null, 2) + "\n", { mode: 0o600 });
  ' >/dev/null 2>&1
}

install_claudemem() {
  # Входит в основной набор с 1.1.0; отдельно ставится фразой «поставь память». Хранит содержимое сессий на этом компьютере.
  if claudemem_ready; then ok claude-mem; return 0; fi
  local cl; cl="$(find_claude)" || { fail claude-mem "команда claude не найдена"; return 0; }
  command -v git >/dev/null 2>&1 || { wait_for git "нужен Git, см. раздел «Git и Node.js» навыка nabor"; return 0; }
  command -v node >/dev/null 2>&1 || { wait_for "Node.js" "нужен для памяти, см. раздел «Git и Node.js» навыка nabor"; return 0; }
  need_bun || return 0
  step "настраиваю память (автообновление и телеметрия выключены)"
  claudemem_config || { fail claude-mem "не удалось записать ~/.claude-mem/settings.json (файл повреждён?)"; return 0; }
  market_pinned "$CLAUDEMEM_SPEC" "$CLAUDEMEM_MARKET" "$CLAUDEMEM_SHA" claude-mem || { fail claude-mem "$MARKET_WHY"; return 0; }
  step "ставлю claude-mem $CLAUDEMEM_VER (до 5 минут)"
  run_to 300 "$cl" plugin install "claude-mem@$CLAUDEMEM_MARKET" >>"$INSTALL_LOG" 2>&1
  if claudemem_ready; then done_ "claude-mem (при первом запуске сессии докачает около 600 МБ, это один раз; телеметрия и автообновление выключены)"; else fail claude-mem "claude plugin install claude-mem@$CLAUDEMEM_MARKET"; fi
}

# ---------- дизайн-навыки, аудит безопасности ----------
install_design() {
  skill_pinned "$IMPECCABLE_REPO" "$IMPECCABLE_SHA" impeccable
  skill_pinned "$EMIL_REPO" "$EMIL_SHA" emil-design-eng
  skill_pinned "$EMIL_REPO" "$EMIL_SHA" "apple-design animate animation-vocabulary find-animation-opportunities improve-animations" apple-design
}
install_audit() { skill_pinned "$AUDIT_REPO" "$AUDIT_SHA" security-audit; }

# Документы: четыре навыка из одного клона. Ставим только недостающие.
docs_ready() { has_skill docx && has_skill xlsx && has_skill pptx && has_skill pdf; }
install_docs() {
  local -a missing=()
  local n
  for n in docx xlsx pptx pdf; do has_skill "$n" || missing+=("$n"); done
  if [ "${#missing[@]}" -eq 0 ]; then ok "документы (Word, Excel, PowerPoint, PDF)"; return 0; fi
  skill_pinned "$DOCS_REPO" "$DOCS_SHA" "${missing[*]}" "документы (${missing[*]})"
  docs_ready || fail "документы (Word, Excel, PowerPoint, PDF)" "не все четыре навыка встали"
}

# ---------- программы-помощники (только через brew; без brew ручная инструкция) ----------
have_bun() { command -v bun >/dev/null 2>&1 || [ -x "$HOME/.bun/bin/bun" ]; }
install_dep() {  # install_dep <uv|bun>
  local what="$1"
  case "$what" in
    uv) command -v uv >/dev/null 2>&1 && { ok uv; return 0; } ;;
    bun) have_bun && { ok bun; return 0; } ;;
    *) echo "неизвестная программа: $what"; exit 3 ;;
  esac
  if command -v brew >/dev/null 2>&1; then
    export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_ENV_HINTS=1
    if [ "$what" = uv ]; then run_to 600 brew install uv >>"$INSTALL_LOG" 2>&1; else run_to 600 brew install oven-sh/bun/bun >>"$INSTALL_LOG" 2>&1; fi
  else
    # Скачать и сразу выполнить чужой скрипт (curl | bash) плагин не делает никогда. Без Homebrew: ручная установка с официального сайта.
    wait_for "$what" "нет Homebrew: поставьте $what вручную с официального сайта автора (проще всего сначала поставить Homebrew с сайта brew.sh) и напишите «поставь набор» ещё раз"
    return 0
  fi
  if [ "$what" = uv ]; then
    if command -v uv >/dev/null 2>&1; then done_ uv; else fail uv "не поставилась: нужен интернет или Homebrew"; fi
  else
    if have_bun; then done_ bun; else fail bun "не поставилась: нужен интернет или Homebrew"; fi
  fi
}

# ---------- проверка и общая установка ----------
do_check() {
  line find-skills has_skill find-skills
  line humanizer humanizer_ready
  line impeccable has_skill impeccable
  line emil-design-eng has_skill emil-design-eng
  line apple-design has_skill apple-design
  line security-audit has_skill security-audit
  line documents docs_ready
  line superpowers superpowers_ready
  line context7 context7_ready
  line graphify graphify_ready
  line claude-mem claudemem_ready
  line agent-reach agentreach_ready
  # по отдельной просьбе, в основной набор не входит: «опц» не ошибка
  optional playwright playwright_ready
}

# Человек мог написать «не ставь набор» уже во время установки: перед каждым шагом перечитываем состояние.
declined_now() { grep -q '"status": *"declined"' "$AEK_DIR/nabor.json" 2>/dev/null; }
install_all() {
  local step
  # сначала лёгкое и надёжное, потом то, что требует uv или Bun
  # Playwright сюда не входит: только по отдельной просьбе человека (install playwright)
  # claude-mem и Agent Reach в наборе с 1.1.0 и стоят последними (им нужны bun и uv)
  for step in install_findskills install_humanizer install_design install_audit install_superpowers install_docs \
              install_context7 install_graphify install_agentreach install_claudemem; do
    if declined_now; then echo "отказ человека записан: остановил установку перед шагом $step"; return 0; fi
    "$step"
  done
}

# ---------- запуск ----------
cmd="${1:-}"; shift || true
case "$cmd" in install|install-all) ensure_backup ;; esac
case "$cmd" in
  check) do_check; exit 0 ;;
  claude-path) find_claude; exit $? ;;
  deps) install_dep "${1:-}" ;;
  install-all) install_all ;;
  install)
    case "${1:-}" in
      find-skills) install_findskills ;; humanizer) install_humanizer ;;
      impeccable|emil-design-eng|apple-design) install_design ;;
      security-audit) install_audit ;; superpowers) install_superpowers ;; documents|docx|xlsx|pptx|pdf) install_docs ;;
      claude-mem) install_claudemem ;; playwright) install_playwright ;; context7) install_context7 ;;
      agent-reach) install_agentreach ;; graphify) install_graphify ;;
      *) echo "неизвестный инструмент: ${1:-}"; exit 3 ;;
    esac ;;
  *) echo "команды: check | install-all | install <имя> | deps <uv|bun>"; exit 3 ;;
esac

echo "ошибок: $FAILS, ждёт программу: $WAITS"
[ "$FAILS" -gt 0 ] && exit 1
[ "$WAITS" -gt 0 ] && exit 2
exit 0
