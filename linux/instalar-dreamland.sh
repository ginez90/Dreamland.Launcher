#!/usr/bin/env bash
# ChaosAge Dreamland — instalador e launcher (IPL) para Linux Mint Cinnamon / Ubuntu.
#
# Instala o ClassicUO para Linux, o Razor Community Edition e os arquivos do UO do shard,
# cria o atalho no menu e na área de trabalho e abre o jogo.
#
#   bash instalar-dreamland.sh                  instala (ou repara) e abre o jogo
#   ~/.local/bin/chaosage-dreamland             atualiza e abre o jogo (o atalho faz isso)
#   ~/.local/bin/chaosage-dreamland --verificar confere todos os arquivos do UO (hash completo)
#   ~/.local/bin/chaosage-dreamland --desinstalar
#
# Tudo fica na pasta do usuário, sem root; sudo só é pedido para instalar pacotes do apt.

set -uo pipefail

SHARD_NAME="ChaosAge Dreamland"
SLUG="chaosage-dreamland"
MANIFEST_URL="https://www.chaosage.com.br/updates/manifest.json"
NEWS_URL="https://www.chaosage.com.br/updates/novidades.txt"
CUO_URL="https://github.com/ClassicUO/ClassicUO/releases/download/ClassicUO-main-release/ClassicUO-linux-x64-release.zip"
CUO_API="https://api.github.com/repos/ClassicUO/ClassicUO/releases/tags/ClassicUO-main-release"
RAZOR_API="https://api.github.com/repos/markdwags/Razor/releases/latest"

INSTALL_DIR="${DREAMLAND_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/$SLUG}"
CUO_DIR="$INSTALL_DIR/ClassicUO"
RAZOR_DIR="$CUO_DIR/Data/Plugins/Razor"
STATE_DIR="$INSTALL_DIR/.launcher"
LOG_FILE="$STATE_DIR/launcher.log"
BIN_LINK="$HOME/.local/bin/$SLUG"
APP_DESKTOP="${XDG_DATA_HOME:-$HOME/.local/share}/applications/$SLUG.desktop"
ICON_FILE="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/128x128/apps/$SLUG.png"

# Pacotes do Ubuntu/Mint: mono (o Razor é WinForms .NET Framework), libgdiplus (desenho do WinForms),
# zlib (gumps do ClassicUO), python3 (sincronização do manifest), zenity (janelas de progresso).
APT_PACKAGES=(mono-complete libgdiplus zlib1g python3 curl unzip zenity ca-certificates)

GUI=0
if [[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]] && command -v zenity >/dev/null 2>&1 && [[ ! -t 1 ]]; then
    GUI=1
fi

log() {
    mkdir -p "$STATE_DIR" 2>/dev/null
    printf '[%s] %s\n' "$(date '+%F %T')" "$*" >>"$LOG_FILE" 2>/dev/null
}

say() {
    printf '\e[1;33m==>\e[0m %s\n' "$*"
    log "$*"
}

fail() {
    log "ERRO: $*"
    if [[ $GUI -eq 1 ]]; then
        zenity --error --title="$SHARD_NAME" --width=420 --text="$*\n\nDetalhes em:\n$LOG_FILE" 2>/dev/null
    else
        printf '\e[1;31mERRO:\e[0m %s\n' "$*" >&2
    fi
    exit 1
}

# Mostra a saída de um comando de progresso no zenity (linhas "NN" e "# texto") ou no terminal.
progress() {
    local title="$1"
    if [[ $GUI -eq 1 ]]; then
        zenity --progress --title="$SHARD_NAME" --text="$title" --percentage=0 --auto-close --width=480 2>/dev/null
        return $?
    fi
    local line
    while IFS= read -r line; do
        if [[ $line == "# "* ]]; then
            printf '\r\e[K   %s' "${line#\# }"
        fi
    done
    printf '\n'
}

# ---------------------------------------------------------------------------------------------
# Dependências
# ---------------------------------------------------------------------------------------------

check_platform() {
    [[ $(uname -s) == Linux ]] || fail "Este instalador é só para Linux."
    [[ $(uname -m) == x86_64 ]] || fail "O ClassicUO para Linux só existe para 64 bits (x86_64)."
    [[ $EUID -ne 0 ]] || fail "Não rode como root (sem sudo). O jogo é instalado na sua pasta pessoal; a senha será pedida só para instalar pacotes."
}

missing_packages() {
    local pkg
    for pkg in "${APT_PACKAGES[@]}"; do
        if ! dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q 'install ok installed'; then
            printf '%s ' "$pkg"
        fi
    done
}

install_dependencies() {
    local missing
    missing=$(missing_packages)
    [[ -z $missing ]] && return 0

    command -v apt-get >/dev/null 2>&1 || fail "Faltam pacotes ($missing) e este sistema não usa apt. Instale-os manualmente."

    if [[ $GUI -eq 1 ]]; then
        fail "Faltam pacotes do sistema: $missing\n\nAbra um terminal e rode:\nbash \"$INSTALL_DIR/$SLUG.sh\""
    fi

    say "Instalando pacotes necessários: $missing"
    # mono-complete está no repositório "universe", ativo por padrão no Mint.
    sudo apt-get update || fail "apt-get update falhou."
    # shellcheck disable=SC2086
    sudo apt-get install -y $missing || fail "Não foi possível instalar: $missing"
}

# ---------------------------------------------------------------------------------------------
# ClassicUO e Razor CE
# ---------------------------------------------------------------------------------------------

# Identificador da versão publicada: o ClassicUO usa uma tag móvel, então vale a data do asset.
remote_cuo_version() {
    curl -fsSL --max-time 20 "$CUO_API" 2>/dev/null |
        python3 -c 'import json,sys
d=json.load(sys.stdin)
print(next((a["updated_at"] for a in d.get("assets",[]) if a["name"]=="ClassicUO-linux-x64-release.zip"),""))' 2>/dev/null
}

remote_razor_release() {
    # imprime "tag url" do zip x64 da última versão estável do Razor CE
    curl -fsSL --max-time 20 "$RAZOR_API" 2>/dev/null |
        python3 -c 'import json,sys
d=json.load(sys.stdin)
url=next((a["browser_download_url"] for a in d.get("assets",[]) if "x64" in a["name"] and a["name"].endswith(".zip")),"")
print(d.get("tag_name",""), url)' 2>/dev/null
}

download() {
    # download <url> <destino> <descrição>
    local url="$1" out="$2" what="$3"
    if [[ $GUI -eq 1 ]]; then
        curl -fL --retry 3 --retry-delay 3 -o "$out" "$url" 2>&1 |
            stdbuf -oL tr '\r' '\n' |
            stdbuf -oL awk -v w="$what" '/^ *[0-9]+ /{print $1; print "# Baixando " w "... " $1 "%"; fflush()}' |
            progress "Baixando $what..."
        [[ -s $out ]]
    else
        say "Baixando $what..."
        curl -fL --retry 3 --retry-delay 3 --progress-bar -o "$out" "$url"
    fi
}

install_classicuo() {
    local force="${1:-0}" installed remote tmp
    installed=$(cat "$STATE_DIR/classicuo.version" 2>/dev/null || true)
    remote=$(remote_cuo_version)

    if [[ -x $CUO_DIR/ClassicUO.bin.x86_64 && -f $CUO_DIR/cuo.so && $force -eq 0 ]]; then
        if [[ -z $remote || $remote == "$installed" ]]; then
            return 0
        fi
        say "Nova versão do ClassicUO disponível."
    fi

    tmp=$(mktemp -d)
    download "$CUO_URL" "$tmp/cuo.zip" "ClassicUO" || { rm -rf "$tmp"; fail "Falha ao baixar o ClassicUO."; }
    mkdir -p "$CUO_DIR"
    # settings.json, Data/ (perfis, plugins) e capturas do jogador não vêm no zip: são preservados.
    unzip -qo -d "$CUO_DIR" "$tmp/cuo.zip" -x '*.pdb' '*.dbg' '*.debug' 'ClassicUO.bin.osx' ||
        { rm -rf "$tmp"; fail "Falha ao extrair o ClassicUO."; }
    rm -rf "$tmp"
    chmod +x "$CUO_DIR/ClassicUO" "$CUO_DIR/ClassicUO.bin.x86_64"
    [[ -n $remote ]] && printf '%s\n' "$remote" >"$STATE_DIR/classicuo.version"
    say "ClassicUO instalado."
}

install_razor() {
    local force="${1:-0}" installed remote tag url tmp
    installed=$(cat "$STATE_DIR/razor.version" 2>/dev/null || true)
    remote=$(remote_razor_release)
    tag=${remote%% *}
    url=${remote#* }

    if [[ -f $RAZOR_DIR/Razor.exe && $force -eq 0 ]]; then
        if [[ -z $tag || $tag == "$installed" ]]; then
            return 0
        fi
        say "Nova versão do Razor CE disponível ($tag)."
    fi

    [[ -n $tag && $url == http* ]] || fail "Não foi possível consultar a versão do Razor CE no GitHub."

    tmp=$(mktemp -d)
    download "$url" "$tmp/razor.zip" "Razor CE $tag" || { rm -rf "$tmp"; fail "Falha ao baixar o Razor CE."; }
    mkdir -p "$RAZOR_DIR"
    # Profiles/, Macros/ e Scripts/ do jogador nunca são sobrescritos.
    unzip -qo -d "$RAZOR_DIR" "$tmp/razor.zip" -x 'Profiles/*' 'Macros/*' 'Scripts/*' '*.pdb' '*.nsi' '*.nsh' ||
        { rm -rf "$tmp"; fail "Falha ao extrair o Razor CE."; }
    rm -rf "$tmp"
    printf '%s\n' "$tag" >"$STATE_DIR/razor.version"
    say "Razor CE $tag instalado."
}

# ---------------------------------------------------------------------------------------------
# Arquivos do UO (manifest do shard) e settings.json
# ---------------------------------------------------------------------------------------------

# Baixa só a parte do manifest que serve no Linux: a pasta do UO. O ClassicUO/RazorEnhanced
# do manifest são binários Windows e ficam de fora. Hash completo só quando tamanho/data mudam.
sync_uo_files() {
    local full="${1:-0}"
    python3 - "$MANIFEST_URL" "$INSTALL_DIR" "$full" <<'PY' | progress "Atualizando arquivos do jogo..."
import hashlib, json, os, sys, time, urllib.parse, urllib.request

manifest_url, root, full = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
state_dir = os.path.join(root, ".launcher")
state_path = os.path.join(state_dir, "files.json")
os.makedirs(state_dir, exist_ok=True)

def out(line):
    print(line, flush=True)

def err(msg):
    with open(os.path.join(state_dir, "sync-error.txt"), "w") as f:
        f.write(msg)
    sys.exit(2)

def fetch(url, timeout=60):
    req = urllib.request.Request(url, headers={"User-Agent": "DreamlandLauncher-Linux"})
    return urllib.request.urlopen(req, timeout=timeout)

try:
    with fetch(manifest_url, 30) as r:
        manifest = json.load(r)
except Exception as e:
    err(f"Não foi possível baixar o manifest: {e}")

uo_dir = manifest["client"]["uoDirectory"].strip("/")
base = urllib.parse.urljoin(manifest_url, manifest.get("baseUrl", "files/"))
files = [f for f in manifest["files"] if f["path"].split("/")[0] == uo_dir]
root_real = os.path.realpath(root)

try:
    with open(state_path) as f:
        state = json.load(f)
except Exception:
    state = {}

def local_path(rel):
    p = os.path.realpath(os.path.join(root, *rel.split("/")))
    if not p.startswith(root_real + os.sep):
        err(f"Caminho inválido no manifest: {rel}")
    return p

def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def up_to_date(entry, path):
    if not os.path.isfile(path):
        return False
    if entry.get("mode") == "ifMissing":
        return True
    st = os.stat(path)
    if st.st_size != entry["size"]:
        return False
    known = state.get(entry["path"])
    if not full and known and known[0] == st.st_size and known[1] == st.st_mtime_ns and known[2] == entry["sha256"]:
        return True
    if sha256(path) == entry["sha256"]:
        state[entry["path"]] = [st.st_size, st.st_mtime_ns, entry["sha256"]]
        return True
    return False

out("# Conferindo arquivos...")
pending = []
for i, entry in enumerate(files):
    if not up_to_date(entry, local_path(entry["path"])):
        pending.append(entry)
    if i % 10 == 0:
        out(str(int(i * 30 / max(len(files), 1))))

total = sum(e["size"] for e in pending) or 1
done = 0
started = time.time()
last_report = 0.0

for entry in pending:
    path = local_path(entry["path"])
    os.makedirs(os.path.dirname(path), exist_ok=True)
    url = base + urllib.parse.quote(entry["path"])
    tmp = path + ".part"
    for attempt in range(4):
        try:
            h = hashlib.sha256()
            got = 0
            with fetch(url) as r, open(tmp, "wb") as f:
                while True:
                    chunk = r.read(1 << 16)
                    if not chunk:
                        break
                    f.write(chunk)
                    h.update(chunk)
                    got += len(chunk)
                    now = time.time()
                    if now - last_report < 0.3:
                        continue
                    last_report = now
                    pct = 30 + int((done + got) * 69 / total)
                    speed = (done + got) / max(time.time() - started, 0.1) / 1e6
                    out(str(min(pct, 99)))
                    out(f"# {entry['path']}  ({(done + got) / 1e6:.0f}/{total / 1e6:.0f} MB, {speed:.1f} MB/s)")
            if h.hexdigest() != entry["sha256"]:
                raise IOError("hash não confere")
            os.replace(tmp, path)
            st = os.stat(path)
            state[entry["path"]] = [st.st_size, st.st_mtime_ns, entry["sha256"]]
            done += entry["size"]
            break
        except Exception as e:
            if attempt == 3:
                with open(state_path, "w") as f:
                    json.dump(state, f)
                err(f"Falha ao baixar {entry['path']}: {e}")
            time.sleep(3 * (attempt + 1))

with open(state_path, "w") as f:
    json.dump(state, f)
with open(os.path.join(state_dir, "manifest.json"), "w") as f:
    json.dump(manifest, f)
out("100")
out("# Arquivos atualizados.")
PY
    local rc=$?
    if [[ -f $STATE_DIR/sync-error.txt ]]; then
        local msg
        msg=$(cat "$STATE_DIR/sync-error.txt")
        rm -f "$STATE_DIR/sync-error.txt"
        fail "$msg"
    fi
    [[ $rc -eq 0 && -f $STATE_DIR/manifest.json ]] || fail "Atualização cancelada."
}

# Igual ao IPL do Windows: só as chaves do servidor e dos caminhos; o resto do jogador fica.
configure_classicuo() {
    python3 - "$STATE_DIR/manifest.json" "$INSTALL_DIR" "$CUO_DIR/settings.json" "$RAZOR_DIR/Razor.exe" <<'PY' ||
import json, os, sys
manifest_path, root, settings_path, razor = sys.argv[1:5]
with open(manifest_path) as f:
    m = json.load(f)
try:
    with open(settings_path) as f:
        s = json.load(f)
    if not isinstance(s, dict):
        s = {}
except Exception:
    s = {}
c = m["client"]
s["ip"] = m["server"]["host"]
s["port"] = m["server"]["port"]
s["ultimaonlinedirectory"] = os.path.join(root, c["uoDirectory"])
s["encryption"] = c.get("encryption", 0)
if c.get("clientVersion"):
    s["clientversion"] = c["clientVersion"]
s["plugins"] = [razor]
with open(settings_path, "w") as f:
    json.dump(s, f, indent=2)
PY
        fail "Não foi possível gravar o settings.json do ClassicUO."
}

# ---------------------------------------------------------------------------------------------
# Atalhos
# ---------------------------------------------------------------------------------------------

install_icon() {
    mkdir -p "$(dirname "$ICON_FILE")"
    base64 -d >"$ICON_FILE" <<'ICON'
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
ICON
}

install_shortcuts() {
    mkdir -p "$INSTALL_DIR" "$(dirname "$BIN_LINK")" "$(dirname "$APP_DESKTOP")"

    # O script instalado é a cópia que os atalhos chamam (o download pode ser apagado).
    local self
    self=$(readlink -f "${BASH_SOURCE[0]}")
    if [[ $self != "$INSTALL_DIR/$SLUG.sh" ]]; then
        cp -f "$self" "$INSTALL_DIR/$SLUG.sh"
    fi
    chmod +x "$INSTALL_DIR/$SLUG.sh"
    ln -sf "$INSTALL_DIR/$SLUG.sh" "$BIN_LINK"

    install_icon

    cat >"$APP_DESKTOP" <<EOF
[Desktop Entry]
Type=Application
Version=1.0
Name=$SHARD_NAME
Comment=Atualiza e abre o $SHARD_NAME (ClassicUO + Razor CE)
Exec="$INSTALL_DIR/$SLUG.sh"
Path=$INSTALL_DIR
Icon=$ICON_FILE
Terminal=false
Categories=Game;RolePlaying;
StartupNotify=true
Actions=Verificar;Desinstalar;

[Desktop Action Verificar]
Name=Verificar arquivos do jogo
Exec="$INSTALL_DIR/$SLUG.sh" --verificar

[Desktop Action Desinstalar]
Name=Desinstalar
Exec="$INSTALL_DIR/$SLUG.sh" --desinstalar
EOF
    chmod +x "$APP_DESKTOP"

    local desktop_dir
    desktop_dir=$(xdg-user-dir DESKTOP 2>/dev/null || echo "$HOME/Desktop")
    if [[ -d $desktop_dir ]]; then
        cp -f "$APP_DESKTOP" "$desktop_dir/$SLUG.desktop"
        chmod +x "$desktop_dir/$SLUG.desktop"
        # Cinnamon/Nemo só executa lançadores da área de trabalho marcados como confiáveis.
        gio set "$desktop_dir/$SLUG.desktop" metadata::trusted true 2>/dev/null || true
    fi

    update-desktop-database "$(dirname "$APP_DESKTOP")" 2>/dev/null || true
    gtk-update-icon-cache -q "${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor" 2>/dev/null || true
}

uninstall() {
    local desktop_dir
    desktop_dir=$(xdg-user-dir DESKTOP 2>/dev/null || echo "$HOME/Desktop")

    if [[ $GUI -eq 1 ]]; then
        zenity --question --title="$SHARD_NAME" --width=420 \
            --text="Remover o $SHARD_NAME?\n\nSerão apagados:\n$INSTALL_DIR\n(inclui perfis do Razor e configurações do ClassicUO)" 2>/dev/null || exit 0
    else
        read -r -p "Remover $INSTALL_DIR (inclui perfis do Razor e do ClassicUO)? [s/N] " ans
        [[ $ans == [sS]* ]] || exit 0
    fi

    rm -f "$APP_DESKTOP" "$desktop_dir/$SLUG.desktop" "$ICON_FILE" "$BIN_LINK"
    # Só apaga a pasta se ela for mesmo uma instalação nossa.
    if [[ -d $INSTALL_DIR/.launcher && $(basename "$INSTALL_DIR") == "$SLUG" ]]; then
        rm -rf "$INSTALL_DIR"
    fi
    update-desktop-database "$(dirname "$APP_DESKTOP")" 2>/dev/null || true

    if [[ $GUI -eq 1 ]]; then
        zenity --info --title="$SHARD_NAME" --text="$SHARD_NAME removido." 2>/dev/null
    else
        say "$SHARD_NAME removido. Os pacotes do apt (mono etc.) continuam instalados."
    fi
}

# ---------------------------------------------------------------------------------------------
# Jogo
# ---------------------------------------------------------------------------------------------

show_news() {
    [[ $GUI -eq 1 ]] || return 0
    local news
    news=$(curl -fsSL --max-time 10 "$NEWS_URL" 2>/dev/null) || return 0
    [[ -z ${news//[[:space:]]/} ]] && return 0
    local seen="$STATE_DIR/novidades.sha"
    local sum
    sum=$(printf '%s' "$news" | sha256sum | cut -d' ' -f1)
    [[ $(cat "$seen" 2>/dev/null) == "$sum" ]] && return 0
    printf '%s' "$news" | zenity --text-info --title="$SHARD_NAME — Novidades" --width=560 --height=440 2>/dev/null
    printf '%s\n' "$sum" >"$seen"
}

launch() {
    cd "$CUO_DIR" || fail "Pasta do ClassicUO não encontrada: $CUO_DIR"
    say "Abrindo o $SHARD_NAME..."
    # Mono do sistema por padrão: o Razor precisa de System.Net.Http e companhia, que o mono
    # embutido no ClassicUO.bin.x86_64 não traz. DREAMLAND_MONO=embutido usa o do ClassicUO.
    # preemptive evita travamentos do mono com plugins gerenciados.
    if [[ ${DREAMLAND_MONO:-sistema} == embutido ]]; then
        log "Iniciando ClassicUO com o mono embutido"
        MONO_THREADS_SUSPEND=preemptive nohup ./ClassicUO.bin.x86_64 >>"$LOG_FILE" 2>&1 &
    else
        log "Iniciando ClassicUO com o mono do sistema"
        MONO_THREADS_SUSPEND=preemptive nohup mono ClassicUO.exe >>"$LOG_FILE" 2>&1 &
    fi
    disown
}

main() {
    local full=0
    case "${1:-}" in
        --desinstalar | --uninstall)
            uninstall
            exit 0
            ;;
        --verificar)
            full=1
            ;;
        --sem-jogar | "" | --jogar) ;;
        -h | --help)
            sed -n '2,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            fail "Opção desconhecida: $1 (use --help)"
            ;;
    esac

    check_platform
    mkdir -p "$STATE_DIR"
    log "---- $SHARD_NAME (${1:-jogar}) ----"

    if [[ $GUI -eq 0 && ! -f $STATE_DIR/installed ]]; then
        say "Instalando $SHARD_NAME em $INSTALL_DIR"
    fi

    install_dependencies
    install_classicuo
    install_razor
    sync_uo_files "$full"
    configure_classicuo

    if [[ ! -f $STATE_DIR/installed ]]; then
        install_shortcuts
        date '+%F %T' >"$STATE_DIR/installed"
        say "Pronto! Atalho \"$SHARD_NAME\" criado no menu e na área de trabalho."
        say "Primeira vez no Razor: se ficar parado na tela de abertura, clique nela e aperte Enter."
    elif [[ $(readlink -f "${BASH_SOURCE[0]}") != "$INSTALL_DIR/$SLUG.sh" ]]; then
        # Rodou um instalador novo baixado do site: atualiza a cópia instalada e os atalhos.
        install_shortcuts
    fi

    show_news
    [[ ${1:-} == --sem-jogar ]] && exit 0
    launch
}

main "$@"
