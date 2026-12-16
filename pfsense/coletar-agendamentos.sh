#!/bin/sh

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export LC_ALL=C

if [ "$(id -u)" -ne 0 ]; then
    echo "ERRO: execute este script como root."
    exit 1
fi

echo "Hostname: $(hostname -s)"
echo "Coleta (UTC): $(date -u +%FT%TZ)"

secao() {
    printf '\n=== %s ===\n\n' "$1"
}

# Crontab de todos os usuarios

secao "Crontab dos usuarios"

if command -v crontab >/dev/null 2>&1; then
    getent passwd | while IFS=: read -r usuario restante
    do
        if conteudo=$(crontab -u "$usuario" -l 2>&1); then
            printf '\n--- Usuario: %s ---\n' "$usuario"
            printf '%s\n' "$conteudo"
        else
            case "$conteudo" in
                *"no crontab for"*) ;;
                *) printf 'ERRO (%s): %s\n' "$usuario" "$conteudo" ;;
            esac
        fi
    done
else
    echo "Comando crontab nao encontrado."
fi

# Crontab global

secao "Crontab global"

if [ -f /etc/crontab ]; then
    cat /etc/crontab
else
    echo "Arquivo /etc/crontab inexistente."
fi

# Diretorio de crontabs individuais

secao "Arquivos de crontab dos usuarios"

if [ -d /var/cron/tabs ]; then
    ls -la /var/cron/tabs
fi

# Arquivos adicionais do cron

secao "Agendamentos adicionais do cron"

for diretorio in /etc/cron.d /usr/local/etc/cron.d
do
    if [ -d "$diretorio" ]; then
        for arquivo in "$diretorio"/*
        do
            [ -f "$arquivo" ] || continue

            printf '\n--- %s ---\n' "$arquivo"
            cat "$arquivo"
        done
    fi
done

# Scripts periodicos do FreeBSD

secao "Scripts de execucao periodica"

for base in /etc/periodic /usr/local/etc/periodic
do
    for periodo in daily weekly monthly security
    do
        diretorio="$base/$periodo"

        if [ -d "$diretorio" ]; then
            printf '\n--- %s ---\n' "$diretorio"
            ls -la "$diretorio"
        fi
    done
done

# Configuracoes do periodic

secao "Configuracoes do periodic"

for arquivo in \
    /etc/defaults/periodic.conf \
    /etc/periodic.conf \
    /etc/periodic.conf.local \
    /usr/local/etc/periodic.conf
do
    if [ -f "$arquivo" ]; then
        printf '\n--- %s ---\n' "$arquivo"
        cat "$arquivo"
    fi
done

# Tarefas pendentes do comando at

secao "Tarefas pendentes do comando at"

if command -v atq >/dev/null 2>&1; then
    atq
else
    echo "Comando atq nao encontrado."
fi

# Estado do cron

secao "Estado do servico cron"

service cron status

secao "Processos relacionados ao agendamento"

ps auxww | grep -E '[c]ron|[p]eriodic|[a]trun'

secao "Configuracao de inicializacao do cron"

sysrc cron_enable

printf '\n=== Fim da coleta ===\n'

exit 0

