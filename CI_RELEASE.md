# Verificări Android și publicare

Pentru o versiune nouă folosește o ramură `build/messenger-*`. La fiecare push, ambele fluxuri rulează cu acces de citire. Un push mai recent pe aceeași ramură anulează verificările depășite. Pornirea manuală este separată și reconstruiește aplicația. Nu folosi în publicare un rezultat anulat sau de la alt commit.

## Verificări obligatorii

- Android folosește Gradle 9.5.0 bin cu suma oficială SHA-256, verifică wrapperul, rezolvă pachetele blocate și permite Gradle să reutilizeze daemonul în cadrul jobului. Fluxurile de verificare folosesc cache pentru Flutter, Pub și Gradle pe ramuri de compilare de încredere. Cheile de semnare rămân separat. Folosește aceeași ramură pentru a beneficia de cache între rulări.
- Pentru un singur commit care modifică exclusiv PNG-uri existente direct în `test/goldens`, se poate reutiliza candidatul anterior din același flux și aceeași ramură. Sunt necesare succesul Android anterior, identitatea commitului părinte, un singur artefact neexpirat și integritatea SHA-256 a arhivei. O modificare de cod, versiune sau configurație cere compilare. Dacă nu se poate demonstra eligibilitatea, se încearcă o compilare completă. Integritatea APK se verifică din nou. Artefactul este nesemnat, păstrat două zile.
- Cele patru loturi Flutter folosesc partiționarea Flutter pentru întreaga suită. Analiza statică, testele de stres și verificările Python rulează într-un job separat. Verifică toate cele cinci rezultate. Capturile de referință nu se regenerează automat.
- Înainte de semnare verifică ambele fluxuri pentru același SHA și compară digestul arhivei descărcate cu metadatele GitHub Actions. Semnează separat cu cheia existentă. Nu încărca cheia sau parola în GitHub Actions.

## Pregătirea automată a candidatului nesemnat

Dintr-un checkout de încredere, cu Python 3.11+ și gh autentificat cu acces de citire la Actions, rulează imediat după push

```bash
python3 tool/ready_arm64.py "$BRANCH" "$COMMIT_SHA" unsigned.apk
```

Instrumentul așteaptă ambele verificări pentru aceeași ramură și același SHA, respinge artefactele expirate sau ambigue, verifică SHA-256 al arhivei și refuză suprascrierea. Semnează separat numai după succes. Verificarea actualizării și procedura de publicare rămân obligatorii.

## Atașamente mari, fără publicare automată

Încearcă mai întâi încărcarea directă în ciorna GitHub Release. Dacă accesul la uploads.github.com lipsește, folosește procedura de mai jos. APK trebuie să se numească `Messenger-v<VERSIUNE>-arm64-v8a.apk`, iar SUMS trebuie să fie `SHA256SUMS-<VERSIUNE>.txt`. PREVIOUS este APK-ul anterior de încredere. Ciorna trebuie să indice SHA-ul complet al versiunii, să aibă marcajul ABI și suma APK în descriere, fără fișiere încărcate. Nu folosi prerelease pentru canalul actual.

```bash
python3 tool/prepare_attachment.py "$PREVIOUS" "$APK" "$SUMS" split "$STAGE/$VERSION"
```

Publică directorul rezultat sub versiunea corectă în ramura downloads, fără să suprascrii directoarele anterioare. Păstrează arhiva surselor și notele versiunii. DIST_SHA este commitul imuabil al acestor fișiere. Pentru APK utilizează URL-ul GitHub Release în descriere, nu adresele segmentelor.

```bash
gh api "repos/lwxifer10000/Messenger-/releases/$DRAFT_ID" > "$STAGE/draft.json"
python3 tool/prepare_attachment.py "$PREVIOUS" "$APK" "$SUMS" render \
  "$STAGE/draft.json" "$DIST_SHA" "$STAGE/attach.yml"
```

Verifică fișierul generat și adaugă-l ca `.github/workflows/attach.yml` numai pe ramura separată `distribution/attach-<VERSIUNE>` pornită din commitul versiunii. Un push pe această ramură inițiază descărcarea paralelă și atașarea. Jobul nu extrage codul proiectului și nu semnează. Dreptul de scriere este rezervat acelui job, iar tokenul este transmis doar pasului de încărcare. Dacă există deja un atașament sau suma diferă, investighează înainte de reluare.

Descarcă din nou metadatele și rulează `python3 tool/check_update_assets.py "$STAGE/draft.json" "$APK" "$SUMS" --draft`. După publicarea autorizată, repetă verificarea pentru releases/latest fără --draft. Compară APK-ul descărcat și verifică actualizarea peste versiunea anterioară cu `python3 tool/verify_signed_update.py "$PREVIOUS" "$DOWNLOADED_APK"`. Verificarea pe un telefon rămâne separată.

Pentru verificarea rapidă a rutării în dezvoltare folosește `bash tool/check_delivery_fast.sh`. Înainte de lansare rulează ambele fluxuri complete.

## Verificarea și încărcarea directă în ciornă

După semnarea izolată, din checkout-ul curat al commitului testat, folosește Python 3.11+, GitHub CLI și Android Build Tools. Ciorna goală trebuie să indice SHA-ul complet. Suma și marcajul ABI trebuie să existe deja în descriere. Mai întâi poți executa numai verificările.

```bash
python3 tool/stage_release.py "$PREVIOUS" "$APK" "$SUMS" "$BRANCH" "$DRAFT_ID"
```

Pentru încărcarea autorizată a celor două fișiere folosește aceeași comandă cu `--upload`. Comanda verifică semnătura și actualizarea, compară conținutul APK-ului semnat cu artefactul testat și confirmă sumele returnate de GitHub. Refuză ramurile experimentale SMP, alte commituri sau ciorne cu fișiere existente. Nu înlocuiește atașamente. Dacă încărcarea s-a întrerupt, verifică ce fișiere au ajuns în ciornă înaintea unei noi încercări. Publicarea către utilizatori rămâne separată.
