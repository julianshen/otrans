#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
./scripts/fetch-models.sh --install --mlx-only
echo "Hy-MT3 安裝完成。請開啟 OTrans。"
