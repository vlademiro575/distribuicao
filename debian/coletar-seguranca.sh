#!/bin/bash
#############################################################
# Script: coletar-seguranca.sh
# Objetivo: Coletar informações de segurança do servidor
# Compatibilidade: Debian, Ubuntu e Proxmox VE
#############################################################

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export LC_ALL=C

#
#As ateracoes abaixo sao necessarias para evitar
# que o script exiba o less em ambiente cron, paralizando o processo
export TERM=dumb
export PAGER=cat
export SYSTEMD_PAGER=cat
export DEBIAN_FRONTEND=noninteractive
######

echo "Host: $(hostname)"
echo "Coleta (UTC): $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo

#############################################################
# Funções auxiliares
#############################################################

verificar_pacote() {
    local pacote="$1"

    if dpkg-query -W -f='${Status}' "$pacote" 2>/dev/null |
        grep -qx "install ok installed"; then

        dpkg-query -W -f='${Package}: ${Version}\n' "$pacote"
    else
        echo "$pacote: Não instalado"
    fi
}

verificar_servico() {
    local servico="$1"

    echo "Serviço: $servico"
    echo "Estado: $(systemctl is-active "$servico" 2>&1)"
    echo "Inicialização: $(systemctl is-enabled "$servico" 2>&1)"
    echo
}

#############################################################
# Pacotes relacionados à segurança
#############################################################

echo "=== Pacotes relacionados à segurança ==="

for PACOTE in \
    fail2ban \
    unattended-upgrades \
    openssh-server \
    ufw \
    nftables \
    iptables \
    apparmor \
    apparmor-utils \
    selinux-utils \
    auditd \
    sudo \
    debian-security-support \
    intel-microcode \
    amd64-microcode
do
    verificar_pacote "$PACOTE"
done

echo

#############################################################
# Serviços relacionados à segurança
#############################################################

echo "=== Serviços relacionados à segurança ==="

for SERVICO in \
    ssh.service \
    fail2ban.service \
    unattended-upgrades.service \
    nftables.service \
    ufw.service \
    apparmor.service \
    auditd.service \
    pve-firewall.service \
    proxmox-firewall.service
do
    verificar_servico "$SERVICO"
done

#############################################################
# Fail2ban
#############################################################

echo "=== Estado do Fail2ban ==="

if command -v fail2ban-client >/dev/null 2>&1; then
    fail2ban-client status 2>&1
else
    echo "Fail2ban não disponível."
fi

echo

#############################################################
# Atualizações automáticas
#############################################################

echo "=== Configuração de atualizações automáticas ==="

if command -v apt-config >/dev/null 2>&1; then
    apt-config dump |
        grep -E '^APT::Periodic::|^Unattended-Upgrade::' ||
        echo "Nenhuma configuração correspondente encontrada."
fi

echo

echo "=== Timers de atualização do APT ==="

systemctl list-timers --all --no-pager 'apt-daily*' 2>&1

echo

#############################################################
# Atualizações pendentes
#############################################################

echo "=== Atualizações de pacotes pendentes ==="

apt list --upgradable 2>&1

echo

#############################################################
# Data das listas locais do APT
#############################################################

echo "=== Data das listas locais do APT ==="

if [ -d /var/lib/apt/lists ]; then
    find /var/lib/apt/lists -maxdepth 1 -type f \
        -name '*InRelease' \
        -printf '%TY-%Tm-%Td %TH:%TM %f\n' |
        sort
fi

echo

#############################################################
# Reinicialização pendente
#############################################################

echo "=== Reinicialização pendente ==="

if [ -f /var/run/reboot-required ]; then
    cat /var/run/reboot-required

    if [ -f /var/run/reboot-required.pkgs ]; then
        cat /var/run/reboot-required.pkgs
    fi
else
    echo "Marcador de reinicialização pendente não encontrado."
fi

echo

#############################################################
# Firewall UFW
#############################################################

echo "=== Firewall UFW ==="

if command -v ufw >/dev/null 2>&1; then
    ufw status verbose 2>&1
else
    echo "UFW não disponível."
fi

echo

#############################################################
# Firewall nftables
#############################################################

echo "=== Regras do nftables ==="

if command -v nft >/dev/null 2>&1; then
    nft list ruleset 2>&1
else
    echo "nftables não disponível."
fi

echo

#############################################################
# Firewall iptables
#############################################################

echo "=== Regras IPv4 do iptables ==="

if command -v iptables-save >/dev/null 2>&1; then
    iptables-save 2>&1
else
    echo "iptables-save não disponível."
fi

echo

echo "=== Regras IPv6 do iptables ==="

if command -v ip6tables-save >/dev/null 2>&1; then
    ip6tables-save 2>&1
else
    echo "ip6tables-save não disponível."
fi

echo

#############################################################
# Firewall específico do Proxmox
#############################################################

echo "=== Firewall do Proxmox ==="

if command -v pve-firewall >/dev/null 2>&1; then
    pve-firewall status 2>&1
else
    echo "Comando pve-firewall não disponível."
fi

echo

#############################################################
# Configuração efetiva do servidor SSH
#############################################################

echo "=== Configuração efetiva do SSH ==="

if command -v sshd >/dev/null 2>&1; then
    sshd -T 2>&1
else
    echo "Servidor SSH não disponível."
fi

echo

#############################################################
# AppArmor
#############################################################

echo "=== Estado do AppArmor ==="

if command -v aa-status >/dev/null 2>&1; then
    aa-status 2>&1
else
    echo "Comando aa-status não disponível."
fi

echo

#############################################################
# SELinux
#############################################################

echo "=== Estado do SELinux ==="

if command -v getenforce >/dev/null 2>&1; then
    getenforce 2>&1
else
    echo "Comando getenforce não disponível."
fi

echo

#############################################################
# Parâmetros de segurança do kernel
#############################################################

echo "=== Parâmetros de segurança do kernel ==="

for PARAMETRO in \
    kernel.randomize_va_space \
    kernel.kptr_restrict \
    kernel.dmesg_restrict \
    kernel.yama.ptrace_scope \
    kernel.unprivileged_bpf_disabled \
    fs.protected_hardlinks \
    fs.protected_symlinks \
    fs.protected_fifos \
    fs.protected_regular \
    net.ipv4.ip_forward \
    net.ipv4.tcp_syncookies \
    net.ipv4.conf.all.accept_redirects \
    net.ipv4.conf.all.send_redirects \
    net.ipv4.conf.all.accept_source_route \
    net.ipv6.conf.all.accept_redirects
do
    sysctl "$PARAMETRO" 2>&1
done

echo

#############################################################
# Vulnerabilidades do processador
#############################################################

echo "=== Vulnerabilidades do processador ==="

for ARQUIVO in /sys/devices/system/cpu/vulnerabilities/*; do
    [ -f "$ARQUIVO" ] || continue

    printf '%-30s : ' "$(basename "$ARQUIVO")"
    cat "$ARQUIVO"
done

echo

exit 0
