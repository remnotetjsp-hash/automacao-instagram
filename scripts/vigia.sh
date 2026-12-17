#!/bin/bash
# Vigia do publicador: roda o robô a cada 4 minutos durante ~5h40 e, no fim, dispara a próxima execução.
# O cron do GitHub sozinho atrasa ou pula horários; workflow_dispatch feito com o GITHUB_TOKEN cria uma
# execução nova, então a vigia se encadeia sozinha, sem depender de navegador ou computador ligado.
git config user.name "publicador"
git config user.email "publicador@users.noreply.github.com"
# Já deixa a próxima execução na fila (fica aguardando por causa do concurrency). Se esta execução
# for cancelada ou cair no meio, a próxima começa sozinha e a corrente não para.
curl -s -o /dev/null -w "execução seguinte na fila: HTTP %{http_code}\n" -X POST \
  -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json" \
  "https://api.github.com/repos/$GITHUB_REPOSITORY/actions/workflows/publish.yml/dispatches" -d '{"ref":"main"}'
# Confere o token do Instagram no começo de cada execução (mostra só o @ da conta ou o erro, nunca o token)
python3 - <<'PY' || true
import os, json, urllib.request, urllib.parse
u = "https://graph.instagram.com/v22.0/me?" + urllib.parse.urlencode({"fields": "username", "access_token": os.environ.get("IG_TOKEN", "")})
try:
    print("token do Instagram: ok, conta @" + json.load(urllib.request.urlopen(u, timeout=30))["username"])
    q = "https://graph.instagram.com/v22.0/" + os.environ.get("IG_USER_ID", "") + "?" + urllib.parse.urlencode({"fields": "content_publishing_limit{config,quota_usage}", "access_token": os.environ.get("IG_TOKEN", "")})
    d = json.load(urllib.request.urlopen(q, timeout=30))["content_publishing_limit"]["data"][0]
    print("cota de publicacao: teto", d["config"]["quota_total"], "por", d["config"]["quota_duration"], "segundos; usados", d["quota_usage"])
except Exception as e:
    corpo = e.read().decode("utf-8", "replace")[:300] if hasattr(e, "read") else str(e)
    print("token do Instagram: ERRO", corpo)
PY
FIM=$(( $(date +%s) + ${DURACAO_MIN:-340} * 60 ))
salvar() {
  git add queue/fila.csv
  git add queue/metricas.csv queue/metricas_conta.csv 2>/dev/null || true
  git add queue2/fila.csv queue2/cota.txt 2>/dev/null || true
  git add queue3/fila.csv 2>/dev/null || true
  git add queue3/cota.txt 2>/dev/null || true
  git add queue4/fila.csv 2>/dev/null || true
  git add queue4/cota.txt 2>/dev/null || true
  if ! git diff --cached --quiet; then
    git commit -q -m "status da fila"
    for i in 1 2 3; do git pull --rebase --autostash -q origin main && git push -q origin HEAD:main && break; sleep 5; done
  fi
}
importar() {
  # Mídias que chegam por zip no Google Drive (queue/importar.csv: id,drive_id). Cada zip é extraído uma vez em media/ia.
  [ -f queue/importar.csv ] || return 0
  tail -n +2 queue/importar.csv | tr -d '\r' | while IFS=, read -r id drive; do
    [ -z "$id" ] && continue
    [ -f "media/.importado_$id" ] && continue
    curl -sL -o /tmp/imp.zip "https://drive.usercontent.google.com/download?id=$drive&export=download&confirm=t" || continue
    if unzip -tq /tmp/imp.zip >/dev/null 2>&1; then
      mkdir -p media/ia && unzip -oq /tmp/imp.zip -d media/ia && touch "media/.importado_$id" && echo "importado: $id"
    else
      echo "falha ao baixar o zip $id"
    fi
  done
  git add media 2>/dev/null || true
  if ! git diff --cached --quiet; then
    git commit -q -m "midias importadas do Drive"
    for i in 1 2 3; do git pull --rebase --autostash -q origin main && git push -q origin HEAD:main && break; sleep 5; done
  fi
}
while [ "$(date +%s)" -lt "$FIM" ]; do
  git pull --rebase --autostash -q origin main || true
  importar
  python3 scripts/publish.py || echo "robô falhou nesta volta"
  # conta 2 (@leonardo_rezende.adv): fila propria em queue2/, cota propria (ate 100/dia, lida da API)
  if [ -n "$IG_TOKEN_2" ] && [ -f queue2/fila.csv ]; then
    FILA=queue2/fila.csv IG_USER_ID="$IG_USER_ID_2" IG_TOKEN="$IG_TOKEN_2" \
            API_BASE=https://graph.facebook.com/v22.0 \
            python3 scripts/publish.py || echo "robô da conta 2 falhou nesta volta"
  fi
  # conta 3 (@leorezende.advogado): fila propria em queue3/
  if [ -n "$IG_TOKEN_3" ] && [ -f queue3/fila.csv ]; then
    FILA=queue3/fila.csv IG_USER_ID="$IG_USER_ID_3" IG_TOKEN="$IG_TOKEN_3" \
            API_BASE=https://graph.facebook.com/v22.0 \
            python3 scripts/publish.py || echo "robô da conta 3 falhou nesta volta"
  fi
  # conta 4 (@advogado.leorezende): fila propria em queue4/
  if [ -n "$IG_TOKEN_4" ] && [ -f queue4/fila.csv ]; then
    FILA=queue4/fila.csv IG_USER_ID="$IG_USER_ID_4" IG_TOKEN="$IG_TOKEN_4" \
            API_BASE=https://graph.facebook.com/v22.0 \
            python3 scripts/publish.py || echo "robô da conta 4 falhou nesta volta"
  fi
  python3 scripts/metricas.py || true
  salvar
  sleep 240
done
curl -s -o /dev/null -w "próxima execução: HTTP %{http_code}\n" -X POST \
  -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json" \
  "https://api.github.com/repos/$GITHUB_REPOSITORY/actions/workflows/publish.yml/dispatches" -d '{"ref":"main"}'
