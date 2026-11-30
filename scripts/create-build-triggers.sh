#!/bin/bash
# Cria os triggers do Cloud Build que fazem deploy de cada worker no push
# para a main, e dá à service account dos builds as permissões necessárias.
#
# Pré-requisito (manual, uma vez): conectar o repositório no console em
# Cloud Build → Repositórios → Conectar repositório (GitHub, app do Cloud Build).
#
# Pode rodar de novo sem problema: trigger que já existe é pulado e as
# permissões só são adicionadas.
#
# Uso: ./scripts/create-build-triggers.sh   (ou no Cloud Shell)

set -euo pipefail

PROJECT_ID="ai-video-editor-510018"
REPO_OWNER="matemora"
REPO_NAME="video-edit-pipeline"
ORCHESTRATOR_SA="video-editor-orchestrator@${PROJECT_ID}.iam.gserviceaccount.com"

# pasta/job:região do Cloud Run Job
WORKERS=(
  "sync-worker:southamerica-east1"
  "transcription-worker:europe-west1"
  "ai-editor-worker:southamerica-east1"
  "render-worker:southamerica-east1"
  "ingest-service:southamerica-east1"
)

PROJECT_NUMBER=$(gcloud projects describe "$PROJECT_ID" --format="value(projectNumber)")
# Os builds rodam com a service account padrão do Compute, a mesma dos workers.
BUILD_SA="${PROJECT_NUMBER}-compute@developer.gserviceaccount.com"

echo "🔐 Permissões para ${BUILD_SA}"
for role in roles/run.developer roles/artifactregistry.writer roles/logging.logWriter; do
  gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${BUILD_SA}" --role="$role" \
    --condition=None --quiet >/dev/null
  echo "   ✓ ${role}"
done

# Para atualizar um job, quem faz o deploy precisa poder "agir como" a
# service account com que o job roda.
for runtime_sa in "$BUILD_SA" "$ORCHESTRATOR_SA"; do
  gcloud iam service-accounts add-iam-policy-binding "$runtime_sa" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:${BUILD_SA}" --role="roles/iam.serviceAccountUser" \
    --quiet >/dev/null
  echo "   ✓ roles/iam.serviceAccountUser em ${runtime_sa}"
done

echo
echo "⚙️ Triggers"
for entry in "${WORKERS[@]}"; do
  job="${entry%%:*}"
  region="${entry##*:}"
  name="deploy-${job}"

  if gcloud builds triggers describe "$name" --project="$PROJECT_ID" >/dev/null 2>&1; then
    echo "   ⏭️ ${name} já existe"
    continue
  fi

  if ! gcloud builds triggers create github \
      --project="$PROJECT_ID" \
      --name="$name" \
      --description="Deploy de ${job} (${region}) no push para a main" \
      --repo-owner="$REPO_OWNER" \
      --repo-name="$REPO_NAME" \
      --branch-pattern='^main$' \
      --build-config=cloudbuild.yaml \
      --included-files="${job}/**" \
      --substitutions="_DIR=${job},_REGION=${region}" \
      --service-account="projects/${PROJECT_ID}/serviceAccounts/${BUILD_SA}" \
      >/dev/null; then
    echo
    echo "❌ Falhou ao criar ${name}."
    echo "   Se o erro fala de repositório não encontrado/mapeado, conecte o repo antes:"
    echo "   Cloud Build → Repositórios → Conectar repositório → GitHub → ${REPO_OWNER}/${REPO_NAME}"
    exit 1
  fi
  echo "   ✓ ${name} → ${region}"
done

echo
gcloud builds triggers list --project="$PROJECT_ID" \
  --format="table(name,substitutions._DIR,substitutions._REGION,includedFiles.list())"
echo
echo "✅ Pronto. Os triggers só funcionam depois que o cloudbuild.yaml estiver na main."
