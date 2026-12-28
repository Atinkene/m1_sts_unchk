# attendre_alerte <type> <nombre de lignes avant l'attaque> <heure de début>
attendre_alerte() {
  local l
  for _ in $(seq 1 45); do
    l=$(sauv "tail -n +$(($2 + 1)) /var/log/sts/alertes.log | grep -F '$1' | head -1" || true)
    if [ -n "$l" ]; then
      echo "ALERTE de l'IA, $(( $(date +%s) - $3 )) s après le début de l'attaque :"; echo "$l" | python3 -m json.tool --no-ensure-ascii
      return 0
    fi; sleep 2
  done
  echo "Aucune alerte « $1 » en 90 s. Une même alerte n'est répétée qu'après 5 minutes : attendez, puis relancez."
  return 1
}
