# Messenger 0.65.8 · Reconectare Meshtastic și consum de energie

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.65.8/Messenger-v0.65.8.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.65.8/SHA256SUMS-0.65.8.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.65.8)

Dacă ai oprit stația în timpul unei drumeții, poți întrerupe căutările timp de 30 de minute fără să pierzi selecția. Dacă ai oprit doar Bluetooth pe telefon, Messenger poate relua conexiunea când îl reactivezi, înainte să expire intervalul normal de așteptare.

<img src="test/goldens/meshtastic-power-dark.png" width="320" alt="Panou cu trei întreruperi, două reconectări și opțiunea de pauză, folosind date simulate">

## Cum controlezi reconectarea

1. Deschide **Setări → LoRa → Conexiunea cu stația**. Vezi starea legăturii, ritmul căutărilor automate și numărul întreruperilor. După o întrerupere, o reconectare se numără când stația finalizează din nou inițializarea. Prima conectare și încercările eșuate nu cresc acest contor.
2. Când Messenger așteaptă să se reconecteze, poți apăsa **Reîncearcă acum**. Pentru a opri temporar căutările automate, alege **Pauză de 30 de minute**. Butonul este disponibil doar în timpul așteptării. Nu întrerupe o conexiune activă.
3. Ora estimată a reluării apare în panou și în secțiunea LoRa. **Reia acum** încheie pauza mai devreme. Poți continua să folosești conversațiile Messenger prin alte legături disponibile. Pauza se aplică sesiunii curente. Schimbarea stației sau repornirea serviciului o încheie.
4. După oprirea Bluetooth sau pierderea permisiunii Android, Messenger verifică disponibilitatea la următoarele cicluri ale serviciului. Prima verificare are loc după cel puțin 5 secunde, apoi la intervale de minimum 15 secunde. Revenirea în aplicație permite o verificare mai devreme. O pauză aleasă manual rămâne activă.

## Cum se adaptează căutarea

Messenger folosește profilul existent din **Setări → Consum de energie**. Tabelul arată intervalul minim obișnuit după o încercare nereușită. Timpii încep după terminarea încercării.

| Profil de căutare | Când se aplică | Interval minim |
| --- | --- | --- |
| Standard | Mereu activ sau Echilibrat cu ecranul aprins ori telefonul la încărcat | 15 s |
| Redusă | Echilibrat, cu ecranul stins și telefonul pe baterie | 45 s |
| Economică | Economic sau Echilibrat sub 20% baterie, fără încărcare | 90 s |

După eșecuri repetate, intervalul poate crește până la 5 minute. Schimbarea profilului recalculează termenul de la ultima încercare fără a reporni numărătoarea. Revenirea Bluetooth, restabilirea permisiunii sau o comandă manuală pot grăbi reconectarea. Android poate întârzia activitatea în fundal. Pentru funcționare în fundal, serviciul Messenger trebuie să rămână activ.

- Dacă stația Bluetooth este deja asociată, Messenger încearcă legătura directă. Pentru o stație selectată, dar neasociată, căutarea Bluetooth urmărește adresa salvată și se oprește la detectarea ei. La conectare se verifică serviciul Meshtastic.
- În modurile Redusă și Economică, căutarea automată folosește mai puțină energie pentru scanarea Bluetooth și evită căutarea extinsă în rețeaua locală. Pe Wi-Fi, descoperirea prin mDNS și verificarea stației memorate rămân disponibile. Căutarea manuală a stațiilor rămâne disponibilă în toate modurile.
- O conexiune activă păstrează intervalele existente pentru comunicarea cu stația și transferurile foto. Dacă legătura internă se închide sau Android refuză accesul la scriere, sesiunea se încheie și Messenger poate reîncerca.
- Reconectarea nu schimbă setările sau canalele stației și nu retrimite automat texte din **Chat Meshtastic**. [Mesajele Messenger în așteptare](VERSIUNE-0.65.7.md) au reguli separate.

## Ce s-a verificat

Într-o simulare de trei minute, o stație Bluetooth neasociată a rămas indisponibilă. Fiecare căutare a durat 6 secunde, fără alternativă Wi-Fi, iar serviciul a verificat termenul din 5 în 5 secunde. Au pornit **4 căutări în modul Standard, 3 în modul Redusă și 2 în modul Economică**. Rezultatul descrie acest scenariu de test. Economia reală de baterie și conectarea pe hardware fizic rămân de măsurat.

Pentru o probă cu stația ta, conecteaz-o manual, apoi oprește Bluetooth pe telefon. După afișarea stării de așteptare, pune căutarea în pauză și repornește Bluetooth. Verifică dacă pauza se păstrează. Apasă **Reia acum**, așteaptă confirmarea stației și verifică numărul reconectărilor reușite.

## Instalare

Fă o copie de siguranță înainte de actualizare. Codul Android este 6508. APK-ul folosește aceeași cheie de test ca 0.65.7. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează unele resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle și instalarea pe telefon rămân de verificat. [Detalii despre compilare](VERSIUNE-0.64.5.md)
