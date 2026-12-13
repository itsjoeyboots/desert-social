#!/usr/bin/env bash
# Lighthouse, mobile, on the five key pages (phase 8 target: 90+ in every
# category). Builds the preview variant (so the event page exists), serves it
# locally and prints the four scores per page. Reports go to $OUT.
#
# Needs Google Chrome or Chromium on this computer; fetches Lighthouse with npx.
# Another browser: CHROME_PATH=/path/to/chromium. Extra flags (e.g. --no-sandbox
# when running as root in a container): LH_CHROME_FLAGS="--no-sandbox".
# Run: bash tests/lighthouse.sh
set -euo pipefail
cd "$(dirname "$0")/.."
PORT="${PORT:-4351}"
OUT="${OUT:-lighthouse-reports}"
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
PUBLIC_SHOW_ALL=1 npm run build >/dev/null
npx astro preview --port "$PORT" --host 127.0.0.1 >/dev/null 2>&1 &
server=$!
trap 'kill $server 2>/dev/null' EXIT
for i in $(seq 1 60); do curl -fs "http://127.0.0.1:$PORT/" >/dev/null && break; sleep 0.5; done

low=0
for page in / /experiences/ /events/sunset-social/ /membership/ /partners/; do
  name=$(echo "$page" | tr '/' '-' | sed 's/^-//; s/-$//'); name=${name:-home}
  npx -y lighthouse@12 "http://127.0.0.1:$PORT$page" --quiet --form-factor=mobile \
    --only-categories=performance,accessibility,best-practices,seo \
    --chrome-flags="--headless=new ${LH_CHROME_FLAGS:-}" --output=json --output=html --output-path="$OUT/$name" >/dev/null
  line=$(node -e '
    const r = require(process.argv[1]);
    const s = Object.values(r.categories).map((c) => `${c.title} ${Math.round(c.score * 100)}`);
    const min = Math.min(...Object.values(r.categories).map((c) => c.score * 100));
    console.log(`${min >= 90 ? "ok  " : "LOW "} ${process.argv[2]}: ${s.join(" · ")}`);
  ' "$OUT/$name.report.json" "$page")
  echo "$line"
  [[ $line == LOW* ]] && low=$((low + 1))
done
echo "Reports: $OUT/ (open the .report.html files)."
exit $low
