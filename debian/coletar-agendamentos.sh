#!/bin/bash

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export LC_ALL=C

if [[ $EUID -ne 0 ]]; then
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
    while IFS=: read -r usuario restante; do
        if conteudo=$(crontab -u "$usuario" -l 2>&1); then
            printf '\n--- Usuario: %s ---\n' "$usuario"
            printf '%s\n' "$conteudo"
        elif [[ "$conteudo" != *"no crontab for"* ]]; then
            printf 'ERRO (%s): %s\n' "$usuario" "$conteudo"
        fi
    done < <(getent passwd)
else
    echo "Comando crontab nao encontrado."
fi

# Crontab global

secao "Crontab global"

if [[ -f /etc/crontab ]]; then
    cat /etc/crontab
else
    echo "Arquivo /etc/crontab inexistente."
fi

# Arquivos adicionais do cron

secao "Agendamentos em /etc/cron.d"

if [[ -d /etc/cron.d ]]; then
    for arquivo in /etc/cron.d/*; do
        [[ -f "$arquivo" ]] || continue

        printf '\n--- %s ---\n' "$arquivo"
        cat -- "$arquivo"
    done
fi

# Diretorios de execucao periodica

secao "Scripts de execucao periodica"

for diretorio in \
    /etc/cron.hourly \
    /etc/cron.daily \
    /etc/cron.weekly \
    /etc/cron.monthly
do
    if [[ -d "$diretorio" ]]; then
        printf '\n--- %s ---\n' "$diretorio"
        ls -la -- "$diretorio"
    fi
done

# Anacron

secao "Configuracao do Anacron"

if [[ -f /etc/anacrontab ]]; then
    cat /etc/anacrontab
else
    echo "Arquivo /etc/anacrontab inexistente."
fi

# Systemd

secao "Timers do systemd"

if command -v systemctl >/dev/null 2>&1; then

    systemctl list-timers --all --no-pager

    secao "Timers instalados e estado de habilitacao"

    systemctl list-unit-files \
        --type=timer --no-pager

    secao "Configuracao detalhada dos timers"

    while read -r timer restante; do
        [[ "$timer" == *.timer ]] || continue

        printf '\n--- %s ---\n' "$timer"

        systemctl cat "$timer" --no-pager

        # Correcao sugerida
	if [[ "$timer" == *@.timer ]]; then
             echo "$timer: Template de agendamento"
             continue
        fi


        systemctl show "$timer" \
            -p ActiveState \
            -p UnitFileState \
            -p LastTriggerUSec \
            -p NextElapseUSecRealtime \
            -p NextElapseUSecMonotonic \
            -p Triggers

        servicos=$(systemctl show "$timer" \
            -p Triggers --value)

        for servico in $servicos; do
            printf '\n--- Unidade associada: %s ---\n' "$servico"
            systemctl cat "$servico" --no-pager
        done

    done < <(
        systemctl list-unit-files \
            --type=timer --no-legend --no-pager
    )

    secao "Arquivos de timers systemd de usuarios"

    for diretorio in \
        /etc/systemd/user \
        /usr/lib/systemd/user \
        /usr/local/lib/systemd/user
    do
        if [[ -d "$diretorio" ]]; then
            find "$diretorio" -name '*.timer' -ls
        fi
    done

    while IFS=: read -r usuario senha uid gid gecos home shell; do
        diretorio="$home/.config/systemd/user"

        if [[ -d "$diretorio" ]]; then
            printf '\n--- Usuario: %s ---\n' "$usuario"
            find "$diretorio" -name '*.timer' -ls
        fi
    done < <(getent passwd)

else
    echo "Systemd nao encontrado."
fi

# Tarefas agendadas pelo comando at

secao "Tarefas pendentes do comando at"

if command -v atq >/dev/null 2>&1; then
    atq
else
    echo "Comando atq nao instalado."
fi

# Estado dos servicos de agendamento

secao "Estado dos servicos de agendamento"

if command -v systemctl >/dev/null 2>&1; then
    for servico in cron crond anacron atd; do
        printf '%-15s ' "$servico"
        systemctl is-active "$servico.service"
    done
fi

printf '\n=== Fim da coleta ===\n'

exit 0

