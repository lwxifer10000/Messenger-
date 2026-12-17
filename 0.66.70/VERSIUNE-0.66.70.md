# Messenger 0.66.70 pentru Android 12+ ARM64

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.70/Messenger-v0.66.70-arm64-v8a.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.70/SHA256SUMS-0.66.70.txt) · [Verificări tehnice](AUDIT-0.66.70.md)

Versiune de test pentru telefoane și tablete Android 12 sau mai noi, cu procesor ARM64. Pachetul păstrează identificatorul și cheia de semnare din 0.66.69. Instalează peste versiunea anterioară, fără să dezinstalezi Messenger. Este recomandată o copie de siguranță criptată înainte de instalare.

## Cum actualizezi din aplicație

1. Deschide **Setări → Actualizări → Verifică acum**. Poți folosi Wi-Fi sau date mobile.
2. Apasă **Actualizează** în fereastra afișată. Dacă ai amânat actualizarea, poți apăsa **Instalează** în cardul din setări.
3. Dacă Android cere permisiunea de instalare din această sursă, acord-o aplicației Messenger și revino. Când pornești din 0.66.68, poate fi necesar să apeși din nou **Instalează**. De la 0.66.69, Messenger continuă automat la revenirea în aplicație dacă permisiunea a fost acordată.
4. Urmărește progresul în **Actualizări**. Confirmă instalarea în Android. Dacă ai trecut în altă aplicație, verifică și notificările.
5. După instalare, verifică versiunea curentă din setări.

Dacă versiunea instalată nu găsește actualizarea, folosește linkul APK de mai sus. Dacă Android semnalează o semnătură incompatibilă, păstrează aplicația instalată și verifică proveniența pachetului. Dezinstalarea poate șterge datele locale.

**Actualizare automată** permite inclusiv notificarea în fundal pentru o nouă versiune de test dacă folosești deja acest canal. Sistemul Android planifică verificările în funcție de rețea și baterie. Versiunile stabile nu primesc oferte de test. Verificarea manuală rămâne disponibilă când dezactivezi opțiunea automată.

## Bara de scriere

- Atinge camera pentru o fotografie sau ține-o apăsată pentru a filma.
- Ține apăsat microfonul și ridică degetul pentru a trimite mesajul vocal. Glisează la stânga pentru anulare sau în sus pentru a continua înregistrarea fără să ții degetul pe ecran. O atingere scurtă pornește înregistrarea cu butoane de anulare și trimitere.
- Apasă **+** pentru **Galerie**, **Fișier**, **Contact** și **Locație**. Când scrii, butonul de trimitere apare în dreapta, iar **+** se mută în câmpul de text.
- Alege **Arată pozele și clipurile recente** dacă vrei să apară miniaturile deasupra celor patru opțiuni. **Galerie** funcționează și fără acces la fotografiile recente.

<p>
  <img src="test/goldens/messenger-compose70-dark.png" width="270" alt="Bara de scriere, cu butonul plus în dreapta">
  <img src="test/goldens/messenger-panel70-dark.png" width="270" alt="Miniaturi și cele patru opțiuni pentru atașamente">
</p>

Capturi de test cu date simulate. Vezi și [bara](test/goldens/messenger-compose70-light.png) și [panoul](test/goldens/messenger-panel70-light.png) în tema deschisă.

[Pictogramele barei](lib/ui/components/signal_composer_paths.dart) sunt adaptate din [Signal Android](https://github.com/signalapp/Signal-Android/tree/a5642218c72b961f98ebc60be5b2255c04f171cb), Signal Messenger, LLC și colaboratori, sub [licența GNU AGPLv3](LICENSE).

## Cum alegi un atașament

**Galerie** deschide selectorul Android. Pentru acces rapid poți selecta o miniatură din banda orizontală. Aceasta afișează până la 24 de elemente recente, inclusiv durata clipurilor. Pe Android 14 sau mai nou poți permite accesul doar la anumite fotografii și videoclipuri. Dacă refuzi, poți alege în continuare fișiere individuale prin selectorul Android.

Glisează până la capătul benzii pentru **Video** și, în conversațiile individuale compatibile, **Miniatură mesh**. Pentru fotografii și videoclipuri se păstrează limita de 2 GB pe fișier în conversațiile directe, în funcție de conexiune. La trimiterea prin Meshtastic folosește miniatura specială.

**Fișier** deschide selectorul de documente Android. Limitele depind de rută și de tipul conversației.

**Contact** deschide agenda. Alege numărul și verifică numele, numărul și destinatarul înainte de trimitere. Persoana care primește contactul poate deschide editorul Android pentru a-l salva. Versiunile mai vechi afișează numele și numărul ca text.

**Locație** permite alegerea poziției curente sau lipirea coordonatelor. Verifică punctul înainte de a confirma trimiterea. Se transmite un singur punct, fără urmărire în timp real.

[Actualizări și bife de livrare](VERSIUNE-0.66.69.md) · [Apeluri și redare video](VERSIUNE-0.66.68.md)
