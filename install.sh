#!/usr/bin/env bash
# FG Greeter - instalador universal (apt, dnf, pacman, zypper, xbps, apk)
#
# Uso:
#   ./install.sh [opciones]
#
# Opciones:
#   --user NAME        Usuario que se rellena en el greeter (por defecto: el que ejecuta el script)
#   --command CMD      Sesión a lanzar tras el login (por defecto: /usr/local/bin/start-niri)
#   --layout LAYOUT    Layout de teclado XKB (por defecto: autodetectado, o "us")
#   --prefix DIR       Prefijo de instalación (por defecto: /usr/local)
#   --no-deps          No instalar dependencias del sistema
#   --no-config        No tocar la configuración de greetd ni los servicios
#   --uninstall        Desinstalar
#   -h, --help         Mostrar esta ayuda
#
# Se puede lanzar desde un checkout del repo o directamente (clona el repo solo).

set -euo pipefail

REPO_URL="https://github.com/Lummotm/fggreeter"
PREFIX="${PREFIX:-/usr/local}"
SESSION_CMD="/usr/local/bin/start-niri"
GREET_USER=""
LAYOUT=""
INSTALL_DEPS=1
CONFIGURE=1
UNINSTALL=0

c_info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
c_warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
die() {
  printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1
}

usage() {
  sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0
}

while [ $# -gt 0 ]; do
  case "$1" in
  --user)
    GREET_USER="${2:?falta valor}"; shift 2
    ;;
  --command)
    SESSION_CMD="${2:?falta valor}"; shift 2
    ;;
  --layout)
    LAYOUT="${2:?falta valor}"; shift 2
    ;;
  --prefix)
    PREFIX="${2:?falta valor}"; shift 2
    ;;
  --no-deps)
    INSTALL_DEPS=0; shift
    ;;
  --no-config)
    CONFIGURE=0; shift
    ;;
  --uninstall)
    UNINSTALL=1; shift
    ;;
  -h | --help) usage ;;
  *) die "Opción desconocida: $1" ;;
  esac
done

LIBDIR="$PREFIX/lib/fggreeter"
SHAREDIR="$PREFIX/share/fggreeter"
WRAPPER="$PREFIX/bin/fggreeter"
LOGDIR="/var/log/fggreeter"
GREETD_CONF="/etc/greetd/config.toml"

# ---------------------------------------------------------------- privilegios
if [ "$(id -u)" -eq 0 ]; then
  SUDO=""
else
  command -v sudo >/dev/null 2>&1 || die "Necesitas sudo (o ejecutar como root)."
  SUDO="sudo"
fi

# Usuario con el que se compila (nunca root si venimos de sudo)
BUILD_AS=()
if [ "$(id -u)" -eq 0 ] && [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ]; then
  BUILD_AS=(sudo -u "$SUDO_USER" -H)
  DEFAULT_USER="$SUDO_USER"
else
  DEFAULT_USER="$(id -un)"
fi
[ -n "$GREET_USER" ] || GREET_USER="$DEFAULT_USER"
[ "$GREET_USER" != "root" ] || die "Indica un usuario normal con --user NAME."

build_sh() {
  ${BUILD_AS[@]+"${BUILD_AS[@]}"} bash -c 'export PATH="$HOME/.cargo/bin:$PATH"; '"$1"
}

# ---------------------------------------------------------------- init system
init_system() {
  if [ -d /run/systemd/system ]; then
    echo systemd
  elif command -v rc-update >/dev/null 2>&1; then
    echo openrc
  elif [ -d /etc/sv ]; then
    echo runit
  else
    echo unknown
  fi
}
INIT="$(init_system)"

# ---------------------------------------------------------------- desinstalar
if [ "$UNINSTALL" -eq 1 ]; then
  c_info "Desinstalando fggreeter"
  $SUDO rm -rf "$LIBDIR" "$SHAREDIR" "$WRAPPER"
  if [ -f "$GREETD_CONF.fggreeter.bak" ]; then
    c_info "Restaurando $GREETD_CONF desde la copia de seguridad"
    $SUDO mv -f "$GREETD_CONF.fggreeter.bak" "$GREETD_CONF"
  fi
  c_warn "No se ha tocado greetd ni $LOGDIR. Revisa tu servicio de display manager."
  exit 0
fi

# ---------------------------------------------------------------- distro
. /etc/os-release 2>/dev/null || true
DISTRO_IDS=" ${ID:-} ${ID_LIKE:-} "

install_deps() {
  c_info "Instalando dependencias (${ID:-desconocida})"
  case "$DISTRO_IDS" in
  *" arch "* | *" manjaro "* | *" endeavouros "*)
    $SUDO pacman -S --needed --noconfirm base-devel pkgconf git curl \
      wayland libxkbcommon systemd-libs alsa-lib vulkan-icd-loader mesa greetd cage
    ;;
  *" debian "* | *" ubuntu "*)
    $SUDO apt-get update
    $SUDO apt-get install -y build-essential pkg-config git curl \
      libwayland-dev libxkbcommon-dev libudev-dev libasound2-dev \
      libvulkan1 mesa-vulkan-drivers cage
    $SUDO apt-get install -y greetd || c_warn "greetd no está en los repos de tu versión; instálalo a mano: https://git.sr.ht/~kennylevinsen/greetd"
    ;;
  *" fedora "* | *" rhel "* | *" centos "*)
    $SUDO dnf install -y gcc gcc-c++ make pkgconf-pkg-config git curl \
      wayland-devel libxkbcommon-devel systemd-devel alsa-lib-devel \
      vulkan-loader mesa-vulkan-drivers greetd cage
    ;;
  *" suse "* | *" opensuse "*)
    $SUDO zypper --non-interactive install gcc gcc-c++ make pkg-config git curl \
      wayland-devel libxkbcommon-devel systemd-devel alsa-devel \
      libvulkan1 cage greetd
    ;;
  *" void "*)
    $SUDO xbps-install -Sy base-devel pkg-config git curl wayland-devel \
      libxkbcommon-devel eudev-libudev-devel alsa-lib-devel vulkan-loader \
      mesa-vulkan-intel mesa-vulkan-radeon seatd greetd cage
    ;;
  *" alpine "*)
    $SUDO apk add build-base pkgconf git curl wayland-dev libxkbcommon-dev \
      eudev-dev alsa-lib-dev vulkan-loader mesa-vulkan-swrast seatd greetd cage
    ;;
  *)
    c_warn "Distro no reconocida. Instala a mano: toolchain C, pkg-config, wayland, libxkbcommon, udev, alsa, vulkan, greetd y cage."
    ;;
  esac
}

[ "$INSTALL_DEPS" -eq 1 ] && install_deps

# ---------------------------------------------------------------- Rust
if ! build_sh 'command -v cargo' >/dev/null 2>&1; then
  c_info "cargo no encontrado: instalando Rust con rustup (para $(${BUILD_AS[@]+"${BUILD_AS[@]}"} id -un))"
  build_sh 'curl --proto "=https" --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal'
fi

# ---------------------------------------------------------------- fuentes
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -f "$SCRIPT_DIR/Cargo.toml" ] && [ -d "$SCRIPT_DIR/assets" ]; then
  SRC="$SCRIPT_DIR"
else
  c_info "Clonando $REPO_URL"
  SRC="$(mktemp -d)"
  trap 'rm -rf "$SRC"' EXIT
  git clone --depth 1 "$REPO_URL" "$SRC"
  [ ${#BUILD_AS[@]} -eq 0 ] || chown -R "$SUDO_USER" "$SRC"
fi

c_info "Compilando (Bevy tarda unos minutos)"
build_sh "cd '$SRC' && cargo build --release"

BIN="$SRC/target/release/fggreeter"
[ -x "$BIN" ] || die "No se encontró el binario compilado en $BIN"

# ---------------------------------------------------------------- instalar
c_info "Instalando en $PREFIX"
$SUDO install -Dm755 "$BIN" "$LIBDIR/fggreeter"
$SUDO rm -rf "$SHAREDIR/assets"
$SUDO mkdir -p "$SHAREDIR"
$SUDO cp -r "$SRC/assets" "$SHAREDIR/"

# Wrapper que apunta Bevy a sus assets
$SUDO mkdir -p "$PREFIX/bin"
$SUDO tee "$WRAPPER" >/dev/null <<EOF
#!/bin/sh
export BEVY_ASSET_ROOT="$SHAREDIR"
exec "$LIBDIR/fggreeter" "\$@"
EOF
$SUDO chmod 755 "$WRAPPER"

[ "$CONFIGURE" -eq 1 ] || {
  c_info "Hecho (sin configurar greetd)."; exit 0
}

# ---------------------------------------------------------------- sesión
if [ ! -x "$SESSION_CMD" ]; then
  if command -v niri-session >/dev/null 2>&1 && [ "$SESSION_CMD" = "/usr/local/bin/start-niri" ]; then
    c_warn "$SESSION_CMD no existe; creo un wrapper que lanza niri-session."
    $SUDO tee "$SESSION_CMD" >/dev/null <<'EOF'
#!/bin/sh
exec niri-session
EOF
    $SUDO chmod 755 "$SESSION_CMD"
  else
    c_warn "$SESSION_CMD no existe o no es ejecutable. Créalo antes de reiniciar o no podrás entrar."
  fi
fi

# ---------------------------------------------------------------- greetd
command -v greetd >/dev/null 2>&1 || c_warn "greetd no está instalado."
CAGE="$(command -v cage || true)"
[ -n "$CAGE" ] || die "cage no está instalado (necesario para ejecutar el greeter)."

# Usuario del sistema con el que corre el greeter
GREETER_SYS_USER=""
for u in greeter _greetd greetd; do
  if id "$u" >/dev/null 2>&1; then
    GREETER_SYS_USER="$u"; break
  fi
done
if [ -z "$GREETER_SYS_USER" ]; then
  c_info "Creando usuario de sistema 'greeter'"
  $SUDO useradd --system --create-home --shell /usr/sbin/nologin greeter 2>/dev/null ||
    $SUDO adduser -S -D -s /sbin/nologin greeter
  GREETER_SYS_USER="greeter"
fi
for g in video render input seat; do
  getent group "$g" >/dev/null 2>&1 && $SUDO usermod -aG "$g" "$GREETER_SYS_USER" 2>/dev/null || true
done

# Layout de teclado
if [ -z "$LAYOUT" ]; then
  LAYOUT="$(localectl status 2>/dev/null | awk '/X11 Layout/ {print $3}' || true)"
  [ -n "$LAYOUT" ] && [ "$LAYOUT" != "(unset)" ] || LAYOUT="us"
fi

# Logs
$SUDO install -d -m 0755 -o "$GREETER_SYS_USER" -g "$(id -gn "$GREETER_SYS_USER")" "$LOGDIR"

# Config de greetd
$SUDO mkdir -p "$(dirname "$GREETD_CONF")"
if [ -f "$GREETD_CONF" ] && [ ! -f "$GREETD_CONF.fggreeter.bak" ]; then
  $SUDO cp -a "$GREETD_CONF" "$GREETD_CONF.fggreeter.bak"
  c_info "Copia de seguridad: $GREETD_CONF.fggreeter.bak"
fi

ENV_BIN="$(command -v env)"
GREETER_LINE="$ENV_BIN XKB_DEFAULT_LAYOUT=$LAYOUT RUST_BACKTRACE=1 $CAGE -s -m last -- $WRAPPER --user $GREET_USER --command $SESSION_CMD --log-file $LOGDIR/fggreeter.log"

$SUDO tee "$GREETD_CONF" >/dev/null <<EOF
[terminal]
vt = 1

[default_session]
command = "$GREETER_LINE"
user = "$GREETER_SYS_USER"
EOF

# ---------------------------------------------------------------- servicio
c_info "Activando greetd ($INIT)"
case "$INIT" in
systemd)
  # -f sustituye el display-manager.service activo (gdm, sddm, lightdm...)
  $SUDO systemctl enable -f greetd.service
  $SUDO systemctl set-default graphical.target
  ;;
openrc)
  $SUDO rc-update add seatd default 2>/dev/null || true
  $SUDO rc-update add greetd default
  ;;
runit)
  $SUDO ln -sf /etc/sv/seatd /var/service/ 2>/dev/null || true
  $SUDO ln -sf /etc/sv/greetd /var/service/
  ;;
*)
  c_warn "Init no reconocido: activa el servicio greetd manualmente."
  ;;
esac

cat <<EOF

 Listo.
   Binario : $WRAPPER
   Assets  : $SHAREDIR/assets
   Config  : $GREETD_CONF
   Sesión  : $SESSION_CMD   (usuario: $GREET_USER, teclado: $LAYOUT)
   Logs    : $LOGDIR/fggreeter.log

 Reinicia para probarlo. Si falla, entra por otra TTY (Ctrl+Alt+F2) y revisa el log.
 Para desinstalar: ./install.sh --uninstall
EOF
