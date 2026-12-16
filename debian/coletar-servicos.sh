#!/bin/bash
#############################################################
# Script: coletar-servicos.sh
# Objetivo: Coletar informações sobre serviços e processos
# Compatibilidade: Debian, Ubuntu e Proxmox VE
#############################################################

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export LC_ALL=C
export TERM=dumb
export PAGER=cat
export SYSTEMD_PAGER=cat
export SYSTEMD_COLORS=0

echo "Host: $(hostname)"
echo "Coleta (UTC): $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo

#############################################################
# Estado geral do systemd
#############################################################

echo "=== Estado geral do sistema ==="
systemctl is-system-running
echo

#############################################################
# Serviços em execução
#############################################################

echo "=== Serviços em execução ==="
systemctl list-units \
    --type=service \
    --state=running \
    --no-pager \
    --full
echo

#############################################################
# Serviços carregados
#############################################################

echo "=== Todos os serviços carregados ==="
systemctl list-units \
    --type=service \
    --all \
    --no-pager \
    --full
echo

#############################################################
# Serviços instalados
#############################################################

echo "=== Arquivos de unidades de serviço instalados ==="
systemctl list-unit-files \
    --type=service \
    --no-pager \
    --full
echo

#############################################################
# Serviços habilitados
#############################################################

echo "=== Serviços habilitados na inicialização ==="
systemctl list-unit-files \
    --type=service \
    --state=enabled,enabled-runtime \
    --no-pager \
    --full
echo

#############################################################
# Serviços com falhas
#############################################################

echo "=== Serviços com falhas ==="
systemctl list-units \
    --type=service \
    --state=failed \
    --no-pager \
    --full
echo

#############################################################
# Sockets
#############################################################

echo "=== Sockets do systemd ==="
systemctl list-sockets \
    --all \
    --no-pager \
    --full
echo

#############################################################
# Inicialização
#############################################################

echo "=== Target padrão de inicialização ==="
systemctl get-default
echo

echo "=== Tempo de inicialização do sistema ==="
systemd-analyze time 2>&1
echo

echo "=== Dependências da inicialização ==="
systemctl list-dependencies \
    --no-pager \
    --plain \
    default.target
echo

#############################################################
# Processos
#############################################################

echo "=== Processos com maior consumo de CPU ==="
ps -eo pid,ppid,user,stat,pcpu,pmem,comm \
    --sort=-pcpu | head -n 21
echo

echo "=== Processos com maior consumo de memória ==="
ps -eo pid,ppid,user,stat,pcpu,pmem,rss,comm \
    --sort=-rss | head -n 21
echo

#############################################################
# Processos zumbis
#############################################################

echo "=== Processos zumbis ==="
ps -eo pid,ppid,user,stat,comm | awk '
    NR == 1 { print; next }
    $4 ~ /^Z/ { print; encontrados++ }
    END {
        if (!encontrados)
            print "Nenhum processo zumbi identificado."
    }
'
echo

#############################################################
# Erros recentes
#############################################################

echo "=== Erros registrados nas últimas 24 horas ==="

journalctl \
    --since "24 hours ago" \
    --priority=err \
    --no-pager \
    --output=short-iso \
    -n 200

echo

exit 0

