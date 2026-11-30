#!/bin/bash
# Liga a limpeza automática de imagens antigas no Artifact Registry.
#
# Cada deploy sobe uma imagem nova e as anteriores ficam lá, cobrando
# armazenamento. A imagem do transcription-worker (CUDA + WhisperX) tem
# vários GB, então isso cresce rápido.
#
# A política (artifact-registry/cleanup-policy.json) mantém só a versão mais
# recente do transcription-worker (~8 GB cada) e as 5 mais recentes dos
# outros workers (dá para voltar até 5 deploys). O resto é apagado: imagens
# sem tag e qualquer uma com mais de 7 dias.
#
# Uso:
#   ./scripts/setup-artifact-cleanup.sh          # dry-run: só mostra
#   ./scripts/setup-artifact-cleanup.sh --apply  # liga de verdade
#
# A limpeza roda em segundo plano pelo Google; pode levar até 1 dia para as
# imagens sumirem e o armazenamento cair.

set -euo pipefail

PROJECT_ID="ai-video-editor-510018"
LOCATION="southamerica-east1"
REPOSITORY="video-editor"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
POLICY="${SCRIPT_DIR}/../artifact-registry/cleanup-policy.json"

APPLY=false
[[ "${1:-}" == "--apply" ]] && APPLY=true

echo "📦 Repositórios do Artifact Registry no projeto (tamanho em MB):"
gcloud artifacts repositories list --project="$PROJECT_ID" \
  --format="table(name.basename(),location,format,sizeBytes.size(units_in=1,units_out=1048576))"
echo

echo "🖼️ Versões guardadas por imagem em ${REPOSITORY}:"
gcloud artifacts docker images list \
  "${LOCATION}-docker.pkg.dev/${PROJECT_ID}/${REPOSITORY}" \
  --project="$PROJECT_ID" --format="value(package.basename())" \
  | sort | uniq -c | sort -rn
echo

if $APPLY; then
  echo "🧹 Aplicando a política de limpeza (valendo)..."
  gcloud artifacts repositories set-cleanup-policies "$REPOSITORY" \
    --project="$PROJECT_ID" --location="$LOCATION" \
    --policy="$POLICY" --no-dry-run

  # O `gcloud builds submit` (deploy do transcription-worker) guarda o código
  # enviado neste bucket; apaga o que tiver mais de 7 dias.
  BUILD_BUCKET="gs://${PROJECT_ID}_cloudbuild"
  if gcloud storage buckets describe "$BUILD_BUCKET" >/dev/null 2>&1; then
    LIFECYCLE=$(mktemp)
    echo '{"rule":[{"action":{"type":"Delete"},"condition":{"age":7}}]}' > "$LIFECYCLE"
    gcloud storage buckets update "$BUILD_BUCKET" --lifecycle-file="$LIFECYCLE"
    rm -f "$LIFECYCLE"
    echo "   ✓ ${BUILD_BUCKET}: arquivos com mais de 7 dias serão apagados"
  fi
  echo
  echo "✅ Limpeza ligada. As imagens antigas somem em até 1 dia."
else
  echo "🔎 Dry-run: a política fica registrada só para simulação, nada é apagado."
  gcloud artifacts repositories set-cleanup-policies "$REPOSITORY" \
    --project="$PROJECT_ID" --location="$LOCATION" \
    --policy="$POLICY" --dry-run
  echo
  echo "O resultado da simulação (o que seria apagado) aparece no Cloud Logging"
  echo "em algumas horas, nos logs do Artifact Registry."
  echo "Para ligar de verdade: $0 --apply"
fi
