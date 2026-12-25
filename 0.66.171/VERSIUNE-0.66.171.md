# Messenger 0.66.171

Android ARM64 · 6771 · Test

- Un vecin LAN inactiv nu mai provoacă o retrimitere automată prin SimpleX înainte de expirarea așteptării Nostr.
- Live Location poate relua transmiterea după o conexiune lentă fără să prelungească valabilitatea coordonatelor.
- Dacă recepția nu a pornit în fundal, Android verifică din nou după apeluri și localizare. Încercările se răresc după primele două eșecuri.
- Messenger citește mesajele și semnalizarea primită înainte de verificarea încărcărilor SimpleX. Interogările de stare împart un buget de o secundă pe ciclu.
- Restaurarea elimină identificatorii și termenele vechilor transporturi din mesajele în așteptare. Retrimiterea rămâne manuală.
- Apelurile de grup evită retrimiterea prin internet a cadrelor audio deja confirmate, expirate sau retransmise.
- Copiile automate reîncearcă de până la două ori după erori temporare de scriere. Aplicația înregistrează refuzul Android de a programa copia.
- Verificările de fundal pot fi mai rare în timpul așteptării confirmării Nostr.

## Limite

Versiunea păstrează cheia de test. Testele cu transporturi simulate nu măsoară autonomia sau continuitatea apelurilor pe două telefoane reale. Android decide când rulează copiile automate. Verificați data ultimei copii reușite.
