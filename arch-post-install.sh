
#!/usr/bin/env bash

# ==========================================================
# ARCH LINUX POST-INSTALL MANAGER
# Menu interativo de pós-instalação
# ==========================================================

set -o pipefail

VERSION="1.0"
LOG="$HOME/arch-post-install.log"

# Cores
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
RESET='\033[0m'

# ----------------------------------------------------------
# FUNÇÕES BÁSICAS
# ----------------------------------------------------------

msg() {
    echo -e "${GREEN}[+]${RESET} $1"
}

warn() {
    echo -e "${YELLOW}[!]${RESET} $1"
}

error() {
    echo -e "${RED}[ERRO]${RESET} $1"
}

pause() {
    echo
    read -rp "Pressione ENTER para continuar..."
}

check_arch() {
    if [[ ! -f /etc/arch-release ]]; then
        error "Este script foi desenvolvido para Arch Linux."
        exit 1
    fi
}

check_root() {
    if [[ "$EUID" -eq 0 ]]; then
        error "Execute como usuário normal, sem sudo."
        exit 1
    fi
}

confirm() {
    local answer
    read -rp "$1 [s/N]: " answer
    [[ "$answer" =~ ^[sS]$ ]]
}

install_packages() {
    local packages=("$@")
    local missing=()
    local package

    for package in "${packages[@]}"; do
        if ! pacman -Q "$package" &>/dev/null; then
            missing+=("$package")
        fi
    done

    if ((${#missing[@]} == 0)); then
        msg "Todos os pacotes já estão instalados."
        return 0
    fi

    sudo pacman -S --needed "${missing[@]}"
}

update_system() {
    msg "Atualizando sistema..."
    sudo pacman -Syu
}

# ----------------------------------------------------------
# IDENTIFICAÇÃO DO KERNEL
# ----------------------------------------------------------

detect_kernel() {
    if pacman -Qq linux &>/dev/null; then
        echo "linux"
    elif pacman -Qq linux-lts &>/dev/null; then
        echo "linux-lts"
    elif pacman -Qq linux-zen &>/dev/null; then
        echo "linux-zen"
    elif pacman -Qq linux-hardened &>/dev/null; then
        echo "linux-hardened"
    else
        echo "custom"
    fi
}

install_kernel_headers() {
    local kernel
    kernel=$(detect_kernel)

    case "$kernel" in
        linux|linux-lts|linux-zen|linux-hardened)
            install_packages "${kernel}-headers" dkms
            ;;
        *)
            warn "Kernel personalizado detectado."
            warn "Instale os headers correspondentes manualmente."
            return 1
            ;;
    esac
}

# ----------------------------------------------------------
# AUR / YAY
# ----------------------------------------------------------

install_yay() {
    if command -v yay &>/dev/null; then
        msg "yay já está instalado."
        return 0
    fi

    msg "Instalando dependências do yay..."
    install_packages git base-devel || return 1

    local build_dir="$HOME/.cache/yay/yay"

    mkdir -p "$HOME/.cache/yay" || return 1

    if [[ ! -d "$build_dir/.git" ]]; then
        git clone https://aur.archlinux.org/yay.git "$build_dir" || return 1
    else
        git -C "$build_dir" pull --ff-only || return 1
    fi

    msg "Compilando yay..."

    (
        cd "$build_dir" || exit 1
        makepkg -si
    )
}

# ----------------------------------------------------------
# BRAVE BROWSER (AUR)
# ----------------------------------------------------------

install_brave() {
    msg "Instalando Brave Browser pelo AUR..."

    if pacman -Q brave-bin &>/dev/null; then
        msg "Brave já está instalado."
        return 0
    fi

    install_yay || {
        error "Não foi possível instalar o yay."
        return 1
    }

    msg "Instalando Brave Browser..."

    yay -S --needed brave-bin || {
        error "Falha ao instalar o Brave."
        return 1
    }

    msg "Brave Browser instalado com sucesso!"
}

# ----------------------------------------------------------
# GRUPOS E PERMISSÕES
# ----------------------------------------------------------

add_user_group() {
    local group="$1"

    if ! getent group "$group" >/dev/null; then
        warn "Grupo $group não existe. Instale o pacote correspondente primeiro."
        return 1
    fi

    if id -nG "$USER" | grep -qw "$group"; then
        msg "Usuário já pertence ao grupo $group."
        return 0
    fi

    if confirm "Adicionar $USER ao grupo $group?"; then
        sudo usermod -aG "$group" "$USER"
        msg "Usuário adicionado ao grupo $group."
        warn "É necessário encerrar a sessão e entrar novamente."
    fi
}

configure_permissions() {
    echo
    warn "Alguns grupos concedem privilégios elevados."

    add_user_group "wireshark"

    if getent group docker >/dev/null; then
        warn "O grupo docker equivale, na prática, a acesso root."
        if confirm "Deseja adicionar seu usuário ao grupo docker?"; then
            sudo usermod -aG docker "$USER"
        fi
    fi

    add_user_group "vboxusers"
}

# ----------------------------------------------------------
# INSTALAÇÃO POR CATEGORIA
# ----------------------------------------------------------

install_base() {
    msg "Instalando ferramentas essenciais..."

    install_packages \
        base-devel \
        git \
        curl \
        wget \
        unzip \
        zip \
        nano \
        vim \
        htop \
        fastfetch \
        jq \
        tree \
        rsync
}

install_desktop() {
    msg "Instalando ferramentas do ambiente gráfico..."

    install_packages \
        hyprland \
        waybar \
        ttf-jetbrains-mono-nerd

    msg "Atualizando cache das fontes..."
    fc-cache -fv
}

install_development() {
    msg "Instalando ferramentas de desenvolvimento..."

    install_packages \
        python \
        python-pip \
        python-virtualenv \
        ansible \
        vagrant

    if confirm "Deseja instalar o VS Code da Microsoft pelo AUR?"; then
        install_yay || return 1
        yay -S --needed visual-studio-code-bin
    fi
}

install_docker() {
    msg "Instalando Docker..."

    install_packages docker docker-compose docker-buildx || return 1

    msg "Habilitando serviço Docker..."
    sudo systemctl enable --now docker.service || return 1

    if confirm "Adicionar usuário ao grupo docker? (acesso equivalente a root)"; then
        add_user_group docker
    fi
}

install_virtualbox() {
    msg "Instalando VirtualBox..."

    install_kernel_headers || {
        warn "Não foi possível identificar os headers do kernel."
        return 1
    }

    install_packages virtualbox virtualbox-host-dkms virtualbox-guest-iso || return 1

    msg "Compilando módulos DKMS..."
    sudo dkms autoinstall || return 1

    if confirm "Carregar módulo vboxdrv agora?"; then
        sudo modprobe vboxdrv || warn "Não foi possível carregar vboxdrv."
    fi

    add_user_group vboxusers

    warn "Se necessário, reinicie o computador para carregar os módulos."
}

install_network_tools() {
    msg "Instalando ferramentas de rede..."

    install_packages \
        wireshark-qt \
        nmap \
        tcpdump \
        traceroute \
        bind \
        net-tools \
        inetutils

    configure_permissions
}

# ----------------------------------------------------------
# VERIFICAÇÃO DO SISTEMA
# ----------------------------------------------------------

system_status() {
    clear

    echo -e "${CYAN}======= STATUS DO SISTEMA =======${RESET}"
    echo

    echo "Distribuição:"
    cat /etc/os-release | grep PRETTY_NAME

    echo
    echo "Kernel:"
    uname -r

    echo
    echo "Ambiente gráfico:"
    echo "${XDG_CURRENT_DESKTOP:-Não identificado}"

    echo
    echo "Pacotes principais:"

    for package in \
        yay \
        brave-bin \
        docker \
        virtualbox \
        vagrant \
        ansible \
        wireshark-qt \
        waybar \
        hyprland; do

        if command -v "$package" &>/dev/null || pacman -Q "$package" &>/dev/null; then
            echo -e "${GREEN}[INSTALADO]${RESET} $package"
        else
            echo -e "${RED}[AUSENTE]${RESET} $package"
        fi
    done

    echo
    echo "Serviço Docker:"
    systemctl is-active docker 2>/dev/null || true

    echo
    echo "Grupos do usuário:"
    groups

    pause
}

# ----------------------------------------------------------
# INSTALAÇÃO COMPLETA
# ----------------------------------------------------------

install_all() {
    warn "A instalação completa pode instalar muitos pacotes."
    warn "O VirtualBox requer módulos compatíveis com seu kernel."

    if ! confirm "Deseja continuar?"; then
        return
    fi

    update_system || return 1
    install_base || return 1
    install_desktop || return 1
    install_development || return 1
    install_docker || return 1
    install_virtualbox || return 1
    install_network_tools || return 1

    if confirm "Deseja instalar o yay?"; then
        install_yay || warn "Não foi possível instalar o yay."
    fi

    if confirm "Deseja instalar o Brave Browser?"; then
        install_brave || warn "Não foi possível instalar o Brave."
    fi

    msg "Instalação completa finalizada!"
    warn "Verifique o log e reinicie a sessão ou o computador."
}

# ----------------------------------------------------------
# MENU PRINCIPAL
# ----------------------------------------------------------

menu() {
    while true; do
        clear

        echo -e "${CYAN}"
        echo "============================================"
        echo "       ARCH LINUX POST-INSTALL MANAGER"
        echo "                  v$VERSION"
        echo "============================================"
        echo -e "${RESET}"

        echo "Kernel: $(uname -r)"
        echo "Usuário: $USER"
        echo
        echo " [1] Ferramentas essenciais"
        echo " [2] Ambiente gráfico (Hyprland / Waybar)"
        echo " [3] Desenvolvimento (Python / Ansible / Vagrant)"
        echo " [4] Docker e Docker Compose"
        echo " [5] VirtualBox"
        echo " [6] Ferramentas de rede (Wireshark etc.)"
        echo " [7] Instalar yay (AUR)"
        echo " [8] Instalação completa"
        echo " [9] Configurar permissões"
        echo " [10] Atualizar sistema"
        echo " [11] Verificar instalações"
        echo " [12] Instalar Brave Browser (AUR)"
        echo " [0] Sair"
        echo
        read -rp "Escolha uma opção: " option

        case "$option" in
            1) install_base ;;
            2) install_desktop ;;
            3) install_development ;;
            4) install_docker ;;
            5) install_virtualbox ;;
            6) install_network_tools ;;
            7) install_yay ;;
            8) install_all ;;
            9) configure_permissions ;;
            10) update_system ;;
            11) system_status; continue ;;
            12) install_brave ;;
            0)
                msg "Saindo..."
                exit 0
                ;;
            *)
                error "Opção inválida."
                ;;
        esac

        pause
    done
}

# ----------------------------------------------------------
# EXECUÇÃO
# ----------------------------------------------------------

check_arch
check_root

mkdir -p "$(dirname "$LOG")"
touch "$LOG"

exec > >(tee -a "$LOG") 2>&1

menu
