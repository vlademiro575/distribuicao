#!/bin/sh
# Atualizador de scripts de coleta - pfSense / FreeBSD
# Sem argumentos: baixa e valida, sem instalar.
# --apply: instala a versao autenticada e registra a versao local.
set -eu
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export LC_ALL=C
umask 077

erro() { echo "ERRO: $*" >&2; exit 1; }
case "${1:-}" in
    ""|--apply) ;;
    *) erro "Uso: $0 [--apply]" ;;
esac
[ "$#" -le 1 ] || erro "Argumentos em excesso"
[ "$(id -u)" -eq 0 ] || erro "Execute como root"

BASE="/root/distribuicao"
ARQUIVO_CONFIG="$BASE/config.conf"
ASSINANTES="$BASE/allowed_signers"
ESTADO="$BASE/pfsense-versao-instalada"

arquivo_protegido() {
    [ -f "$1" ] && [ ! -L "$1" ] &&
        [ "$(stat -f '%u:%OLp' "$1")" = "0:600" ]
}
diretorio_protegido() {
    [ -d "$1" ] && [ ! -L "$1" ] &&
        [ "$(stat -f '%u:%OLp' "$1")" = "0:700" ]
}
diretorio_protegido "$BASE" || erro "Diretorio de configuracao inseguro"
arquivo_protegido "$ARQUIVO_CONFIG" || erro "config.conf inseguro ou ausente"
arquivo_protegido "$ASSINANTES" || erro "allowed_signers inseguro ou ausente"
unset PLATAFORMA DIRETORIO_ORIGEM URL_DISTRIBUICAO
. "$ARQUIVO_CONFIG" || erro "Falha ao carregar config.conf"
[ "${PLATAFORMA:-}" = pfsense ] || erro "Plataforma incorreta"
DESTINO="${DIRETORIO_ORIGEM:-}"
URL="${URL_DISTRIBUICAO:-}"
URL="${URL%/}"
case "$URL" in
    *\?*|*\#*) erro "URL_DISTRIBUICAO invalida" ;;
    https://?*) ;;
    *) erro "URL_DISTRIBUICAO deve usar HTTPS" ;;
esac
case "$DESTINO" in
    /) erro "Diretorio de scripts invalido" ;;
    /*) diretorio_protegido "$DESTINO" || erro "Diretorio de scripts deve pertencer ao root com permissao 700" ;;
    *) erro "Diretorio de scripts invalido" ;;
esac

# O FreeBSD atual permite bloquear um descritor de arquivo aberto.
exec 9>"$BASE/atualizar-scripts.lock"
lockf -t 0 9 || erro "Atualizacao em andamento ou falha no bloqueio"
TEMP="$(mktemp -d "$BASE/.atualizacao.XXXXXXXX")"
INSTALACAO=""
LIMPEZA_ESTADO=""
limpar() {
    rm -rf "$TEMP"
    [ -z "$INSTALACAO" ] || rm -f "$INSTALACAO"
    [ -z "$LIMPEZA_ESTADO" ] || rm -f "$LIMPEZA_ESTADO"
}
trap limpar EXIT
trap 'exit 1' HUP INT TERM
mkdir "$TEMP/pfsense"

# Lista fechada. weboff.sh e demais scripts locais nao sao gerenciados.
ARQUIVOS="pfsense/coletar-agendamentos.sh pfsense/index.sh pfsense/atualizar-scripts.sh"
VERSAO_ARQUIVO="pfsense/VERSION"

baixar() {
    # Limitar o tamanho de arquivos obtidos; os scripts e manifestos sao pequenos.
    (ulimit -f 4096 && fetch -A -q -T 30 -o "$TEMP/$1" "$URL/$1") ||
        erro "Falha no download: $1"
    [ -s "$TEMP/$1" ] || erro "Arquivo vazio: $1"
}

baixar pfsense/SHA256SUMS
baixar pfsense/SHA256SUMS.sig
ssh-keygen -Y verify -f "$ASSINANTES" -I distribuicao -n distribuicao \
    -s "$TEMP/pfsense/SHA256SUMS.sig" < "$TEMP/pfsense/SHA256SUMS" ||
    erro "Assinatura do manifesto rejeitada"

# Validar formato canonico, lista completa e ausencia de duplicatas.
awk -v lista="$VERSAO_ARQUIVO $ARQUIVOS" '
    BEGIN {
        n=split(lista, caminhos, " ")
        for (i=1; i<=n; i++) esperado[caminhos[i]]=1
    }
    NF != 2 || length($1)!=64 || $1 ~ /[^0-9a-f]/ ||
        $0 != ($1 "  " $2) || !($2 in esperado) || visto[$2]++ { ruim=1 }
    END { if (ruim || NR!=n) exit 1 }
' "$TEMP/pfsense/SHA256SUMS" || erro "Manifesto invalido ou incompleto"

# Nao usar caminhos de rede para construir a lista de instalacao.
for caminho in "$VERSAO_ARQUIVO" $ARQUIVOS; do
    baixar "$caminho"
done
while IFS=' ' read -r hash caminho || [ -n "$hash" ]; do
    calculado="$(sha256 -q "$TEMP/$caminho")" || erro "Falha ao calcular hash"
    [ "$calculado" = "$hash" ] || erro "Integridade rejeitada: $caminho"
    echo "$caminho: OK"
done < "$TEMP/pfsense/SHA256SUMS"

versao_valida() {
    case "$1" in ''|0*|*[!0-9]*) return 1 ;; esac
    [ "${#1}" -le 9 ]
}
hash_valido() {
    case "$1" in *[!0-9a-f]*) return 1 ;; esac
    [ "${#1}" -eq 64 ]
}
VERSAO="$(cat "$TEMP/$VERSAO_ARQUIVO")"
versao_valida "$VERSAO" || erro "Versao invalida"
HASH_MANIFESTO="$(sha256 -q "$TEMP/pfsense/SHA256SUMS")"
ANTERIOR=""
HASH_ANTERIOR=""
if [ -e "$ESTADO" ] || [ -L "$ESTADO" ]; then
    arquivo_protegido "$ESTADO" || erro "Estado local inseguro"
    IFS=' ' read -r ANTERIOR HASH_ANTERIOR SOBRA < "$ESTADO" ||
        erro "Estado local invalido"
    versao_valida "$ANTERIOR" && hash_valido "$HASH_ANTERIOR" && [ -z "$SOBRA" ] ||
        erro "Estado local invalido"
    [ "$VERSAO" -ge "$ANTERIOR" ] || erro "Versao anterior a instalada"
    if [ "$VERSAO" = "$ANTERIOR" ] && [ "$HASH_MANIFESTO" != "$HASH_ANTERIOR" ]; then
        erro "Manifesto diferente para a mesma versao"
    fi
fi

echo "Versao autenticada: $VERSAO"
alterado=0
for caminho in $ARQUIVOS; do
    arquivo="$TEMP/$caminho"
    [ "$(head -n 1 "$arquivo")" = '#!/bin/sh' ] ||
        erro "Interpretador inesperado: $caminho"
    /bin/sh -n "$arquivo" || erro "Sintaxe invalida: $caminho"
    nome="${caminho##*/}"
    alvo="$DESTINO/$nome"
    [ ! -d "$alvo" ] || erro "Destino e um diretorio: $nome"
    if [ -f "$alvo" ] && [ ! -L "$alvo" ] &&
        [ "$(stat -f '%u:%OLp' "$alvo")" = "0:700" ] &&
        cmp -s "$arquivo" "$alvo"; then
        echo "Sem alteracao: $nome"
    else
        echo "Novo ou alterado: $nome"
        alterado=1
    fi
done
if [ "${1:-}" != --apply ]; then
    echo "Validacao concluida. Nenhum script instalado."
    exit 0
fi

if [ "$alterado" -eq 0 ] && [ "$VERSAO" = "$ANTERIOR" ] &&
    [ "$HASH_MANIFESTO" = "$HASH_ANTERIOR" ]; then
    echo "Versao ja instalada. Nenhum backup ou reinstalacao necessario."
    exit 0
fi

# Executar fora do horario da coleta. Preservar scripts locais nao gerenciados.
if [ "$alterado" -ne 0 ]; then
    BACKUP="$(mktemp -d "$BASE/scripts-backup.XXXXXXXX")"
    for caminho in $ARQUIVOS; do
        nome="${caminho##*/}"
        alvo="$DESTINO/$nome"
        if [ -e "$alvo" ] || [ -L "$alvo" ]; then
            cp -pP "$alvo" "$BACKUP/$nome"
        fi
    done
    if [ -e "$ESTADO" ]; then
        cp -p "$ESTADO" "$BACKUP/.estado-anterior"
    fi
    echo "Backup: $BACKUP"
    for caminho in $ARQUIVOS; do
        nome="${caminho##*/}"
        INSTALACAO="$(mktemp "$DESTINO/.instalacao.XXXXXXXX")"
        install -o root -g wheel -m 700 "$TEMP/$caminho" "$INSTALACAO"
        mv -f "$INSTALACAO" "$DESTINO/$nome"
        INSTALACAO=""
    done
fi
LIMPEZA_ESTADO="$(mktemp "$BASE/.estado.XXXXXXXX")"
printf '%s %s\n' "$VERSAO" "$HASH_MANIFESTO" > "$LIMPEZA_ESTADO"
mv -f "$LIMPEZA_ESTADO" "$ESTADO"
LIMPEZA_ESTADO=""
echo "Atualizacao concluida: versao $VERSAO"
