#!/bin/bash

# Carrega variáveis de um arquivo .env local (não versionado), se existir
ENV_FILE="${ENV_FILE:-.env}"
if [[ -f "$ENV_FILE" ]]; then
    set -a
    # shellcheck disable=SC1090
    source "$ENV_FILE"
    set +a
fi

PASTA="${PASTA:-/caminho/para/pasta_monitorada}"
SEEN_FILE="${SEEN_FILE:-./.arquivos_processados.txt}"
WEBHOOK_URL="${WEBHOOK_URL:-http://localhost:5678/webhook/SEU_WEBHOOK_ID}"
SITE_SYNC_URL="${SITE_SYNC_URL:-http://127.0.0.1:5000/api/internal/certificates/sync}"
SITE_API_KEY_FILE="${SITE_API_KEY_FILE:-./.site_api_key}"
INTERVALO="${INTERVALO:-10}"
MOUNT_ID_FILE="${MOUNT_ID_FILE:-./.mount_id}"
N8N_CONTAINER="${N8N_CONTAINER:-n8n}"

mkdir -p "$(dirname "$SEEN_FILE")" "$(dirname "$MOUNT_ID_FILE")"
touch "$SEEN_FILE"

json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/\\n}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\t'/\\t}"
    printf '%s' "$s"
}

check_mount_and_restart_n8n() {
    local mount_id
    mount_id=$(awk -v mp="$PASTA" '$5==mp{print $1}' /proc/self/mountinfo | head -1)

    if [[ -z "$mount_id" ]]; then
	return
    fi

    if [[ -f "$MOUNT_ID_FILE" ]]; then
	local prev_id
	prev_id=$(cat "$MOUNT_ID_FILE")
	if [[ "$mount_id" != "$prev_id" ]]; then
	    echo "$(date '+%Y-%m-%d %H:%M:%S') - Mount CIFS remontado (id $prev_id -> $mount_id). Reiniciando container ${N8N_CONTAINER}..."
	    docker restart "$N8N_CONTAINER" >/dev/null 2>&1
	    echo " - Container ${N8N_CONTAINER} reiniciado"
	fi
    fi

    echo "$mount_id" > "$MOUNT_ID_FILE"
}

# Extrai lotes numéricos (5+ dígitos) de nomes ruins: "128038.pdf .pdf", "116334+128434.pdf", etc.
extract_lotes() {
    local name="$1"
    echo "$name" | grep -oE '[0-9]{5,}' | awk '!seen[$0]++'
}

sync_to_new_site() {
    local caminho="$1"
    local source_name="$2"

    if [[ ! -f "$SITE_API_KEY_FILE" ]]; then
	echo " - AVISO: $SITE_API_KEY_FILE ausente; sync site novo ignorado"
	return 1
    fi

    local key
    key=$(tr -d '\r\n' < "$SITE_API_KEY_FILE")
    if [[ -z "$key" ]]; then
	echo " - AVISO: API key vazia; sync site novo ignorado"
	return 1
    fi

    local tmp
    tmp=$(mktemp /tmp/coa-XXXXXX.pdf)
    cp -- "$caminho" "$tmp"

    local resp http body
    resp=$(curl -sS -X POST "$SITE_SYNC_URL" \
	-H "X-Api-Key: $key" \
	-F "file=@${tmp};type=application/pdf;filename=${source_name}" \
	-F "sourceFileName=${source_name}" \
	-w "\n%{http_code}" || true)
    rm -f -- "$tmp"

    http=$(echo "$resp" | tail -n1)
    body=$(echo "$resp" | sed '$d')
    if [[ "$http" == "200" ]] && echo "$body" | grep -q '"ok":true'; then
	echo " - Sync site novo OK ($source_name)"
	return 0
    fi

    echo " - ERRO sync site novo HTTP ${http}: ${body}"
    return 1
}

sync_all_lotes() {
    local caminho="$1"
    local arquivo="$2"
    local lotes
    lotes=$(extract_lotes "$arquivo")
    if [[ -z "$lotes" ]]; then
	# fallback: tenta com o nome original sanitizado sem espaços
	local clean
	clean=$(echo "$arquivo" | tr -d ' ' | sed 's/\.pdf\.pdf$/.pdf/I')
	sync_to_new_site "$caminho" "$clean"
	return $?
    fi

    local ok=0
    local lote
    while read -r lote; do
	[[ -z "$lote" ]] && continue
	if sync_to_new_site "$caminho" "${lote}.pdf"; then
	    ok=1
	fi
    done <<< "$lotes"

    [[ "$ok" -eq 1 ]]
}

while true
do
    check_mount_and_restart_n8n

    find "$PASTA" -maxdepth 1 -type f -name "*.pdf" | while read -r CAMINHO_COMPLETO
    do
	ARQUIVO=$(basename "$CAMINHO_COMPLETO")

	if [[ "$ARQUIVO" == .* ]]; then
	    continue
	fi

	if grep -qF "$CAMINHO_COMPLETO" "$SEEN_FILE"; then
	    continue
	fi

	TAMANHO1=$(stat -c%s "$CAMINHO_COMPLETO" 2>/dev/null)
	sleep 2
	TAMANHO2=$(stat -c%s "$CAMINHO_COMPLETO" 2>/dev/null)
	if [[ "$TAMANHO1" != "$TAMANHO2" ]]; then
	    continue
	fi

	echo "$(date '+%Y-%m-%d %H:%M:%S') - Novo arquivo detectado: $CAMINHO_COMPLETO"

	echo "$CAMINHO_COMPLETO" >> "$SEEN_FILE"

	PAYLOAD=$(printf '{"caminho": "%s", "nome_arquivo": "%s"}' \
	    "$(json_escape "$CAMINHO_COMPLETO")" \
	    "$(json_escape "$ARQUIVO")")

	curl -s -X POST "$WEBHOOK_URL" \
	    -H "Content-Type: application/json" \
	    -d "$PAYLOAD"
	echo " - Enviado para webhook N8N"

	sync_all_lotes "$CAMINHO_COMPLETO" "$ARQUIVO"
    done

    sleep "$INTERVALO"
done
