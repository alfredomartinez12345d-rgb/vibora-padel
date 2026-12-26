#!/usr/bin/env bash
# Script de descarga para GitHub Actions
# El token viene de la variable de entorno PADEL_API_TOKEN

set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/api.sh"

echo "==> Descargando temporadas..."
get_all "$BASE/seasons" "$OUT/seasons"

# Temporada de Premier Padel: la más reciente que ya tenga algún torneo empezado.
# (En diciembre la API publica ya la temporada siguiente como activa, sin torneos jugados:
#  si se cogiera esa, la web se quedaría sin jugadores hasta el primer torneo del año.)
CANDIDATAS=$(python3 -c "
import json, glob
ss = [s for f in glob.glob('$OUT/seasons_*.json') for s in json.load(open(f)).get('data', [])]
prem = [s for s in ss if 'premier' in (s.get('name') or '').lower()] or ss
prem.sort(key=lambda x: x.get('start_date') or '', reverse=True)
print(' '.join(str(s['id']) for s in prem[:4]))
")
SEASON_ID=""
for CAND in $CANDIDATAS; do
  rm -f "$OUT"/tournaments_*.json
  echo "==> Descargando torneos de la temporada $CAND..."
  get_all "$BASE/seasons/$CAND/tournaments" "$OUT/tournaments" \
    || get_all "$BASE/tournaments?season_id=$CAND" "$OUT/tournaments" || continue
  EMPEZADOS=$(python3 -c "
import json, glob, datetime
hoy = datetime.date.today().isoformat()
ts = [t for f in glob.glob('$OUT/tournaments_*.json') for t in json.load(open(f)).get('data', [])]
print(sum(1 for t in ts if (t.get('connections') or {}).get('season') == '/api/seasons/$CAND' and (t.get('start_date') or '') <= hoy))
")
  echo "  temporada $CAND: $EMPEZADOS torneos empezados"
  SEASON_ID="$CAND"
  [[ "$EMPEZADOS" -gt 0 ]] && break
done
[[ -n "$SEASON_ID" ]] || { echo "Sin temporadas de Premier Padel" >&2; exit 1; }
# Si ninguna tenía torneos empezados, se queda la última probada: vuelve a por la más reciente
if [[ "${EMPEZADOS:-0}" -eq 0 ]]; then
  SEASON_ID="${CANDIDATAS%% *}"; rm -f "$OUT"/tournaments_*.json
  get_all "$BASE/seasons/$SEASON_ID/tournaments" "$OUT/tournaments" \
    || get_all "$BASE/tournaments?season_id=$SEASON_ID" "$OUT/tournaments"
fi
echo "$SEASON_ID" > "$OUT/season.txt"
echo "Temporada: $SEASON_ID"

# Circuito FIP: solo Platinum y Gold de la temporada FIP activa (los Silver son decenas)
FIP_SEASON=$(python3 -c "
import json, glob
ss = [s for f in glob.glob('$OUT/seasons_*.json') for s in json.load(open(f)).get('data', [])]
fip = [s for s in ss if s.get('status') == 'active' and 'fip' in (s.get('name') or '').lower()]
print(max(fip, key=lambda x: x.get('start_date') or '')['id'] if fip else '')
")
: > "$OUT/fip_ids.txt"
echo "$FIP_SEASON" > "$OUT/fip_season.txt"
if [[ -n "$FIP_SEASON" ]]; then
  echo "==> Descargando torneos FIP (temporada $FIP_SEASON)..."
  get_all "$BASE/seasons/$FIP_SEASON/tournaments" "$OUT/tournaments_fip" || echo "  Sin calendario FIP"
  python3 "$DIR/fip.py" "$OUT" "$FIP_SEASON" > "$OUT/fip_ids.txt" || true
  echo "Torneos FIP: $(cat "$OUT/fip_ids.txt")"
fi

# Torneos de la temporada que ya han empezado (los pendientes aún no tienen partidos)
T_IDS=$(python3 -c "
import json, glob, datetime
hoy = datetime.date.today().isoformat()
ts = {t['id']: t for f in glob.glob('$OUT/tournaments_*.json') for t in json.load(open(f)).get('data', [])}
fip = set(int(x) for x in open('$OUT/fip_ids.txt').read().split())
ts = [t for t in ts.values() if ((t.get('connections') or {}).get('season') == '/api/seasons/$SEASON_ID' or t['id'] in fip)
      and (t.get('start_date') or '') <= hoy]
ts.sort(key=lambda t: t.get('start_date') or '', reverse=True)
print(' '.join(str(t['id']) for t in ts))
")
echo "Torneos: $T_IDS"

# Partidos de cada torneo
for TID in $T_IDS; do
  get_all "$BASE/tournaments/$TID/matches" "$OUT/t${TID}_matches" || echo "  Sin partidos del torneo $TID, sigo"
done

# Previas de los torneos Premier (solo para el fantasy; los FIP no tienen previa en la API)
for TID in $T_IDS; do
  grep -qw "$TID" "$OUT/fip_ids.txt" && continue
  get_all "$BASE/tournaments/$TID/matches?draw=qualy&per_page=50" "$OUT/t${TID}_qualy" || echo "  Sin previa del torneo $TID, sigo"
done

# Ranking oficial: la API solo da inscritos de torneos en juego o por jugar.
# Se prueban (sin FIP) el que está en juego y los próximos, y después los últimos jugados.
RANK_TIDS=$(python3 -c "
import json, glob
ts = {t['id']: t for f in glob.glob('$OUT/tournaments_*.json') for t in json.load(open(f)).get('data', [])}
ts = [t for t in ts.values() if (t.get('connections') or {}).get('season') == '/api/seasons/$SEASON_ID'
      and not str(t.get('level') or '').startswith('fip')]
live = [t for t in ts if t.get('status') == 'live']
pend = sorted([t for t in ts if t.get('status') == 'pending'], key=lambda t: t.get('start_date') or '')
done = sorted([t for t in ts if t.get('status') not in ('live', 'pending')], key=lambda t: t.get('start_date') or '', reverse=True)
print(' '.join(str(t['id']) for t in (live + pend + done)[:5]))
")
echo "Torneos para el ranking: $RANK_TIDS"
for RTID in $RANK_TIDS; do
  get_all "$BASE/tournaments/$RTID/players" "$OUT/t${RTID}_players" || { echo "  Sin inscritos del torneo $RTID"; continue; }
  python3 -c "
import json, glob
fs = glob.glob('$OUT/t${RTID}_players_*.json'); n = r = 0; k = set()
for f in fs:
    for p in json.load(open(f)).get('data', []):
        n += 1; r += p.get('ranking') is not None; k |= set(p)
print('  torneo $RTID:', len(fs), 'páginas,', n, 'jugadores,', r, 'con ranking; campos:', sorted(k))"
done

echo "==> Descarga completa en $OUT/"
