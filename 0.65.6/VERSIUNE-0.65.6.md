# Messenger 0.65.6 · Alerte locale și mesaje necitite prin Meshtastic

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.65.6/Messenger-v0.65.6.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.65.6/SHA256SUMS-0.65.6.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.65.6)

Messenger poate afișa notificări Android pentru mesajele din **Chat Meshtastic** când aplicația este în fundal. Notificările sunt generate pe telefon și funcționează fără internet, cont Google sau Firebase. Mesajele radio necitite rămân vizibile în aplicație chiar dacă ai oprit alertele.

<p>
<img src="test/goldens/meshtastic-alerts-dark.png" width="285" alt="Opțiunile de notificare și orele de liniște">
<img src="test/goldens/meshtastic-unread-dark.png" width="285" alt="Patru mesaje radio necitite pe două canale, cu noduri simulate">
</p>

## Cum activezi alertele

1. Selectează manual stația în **Setări → LoRa**. Activează **Retransmitere în fundal** și permite notificările Messenger în Android. Telefonul trebuie să poată menține conexiunea cu stația.
2. Deschide **Setări → LoRa → Alerte Meshtastic**. Alertele sunt oprite la prima instalare și la actualizarea de la 0.65.5.
3. Activează **Alerte pentru mesaje directe**. Pentru a primi și alerte pentru textele adresate întregului canal, bifează **Include mesajele de pe canale**. Aceste preferințe se aplică stațiilor selectate manual pe acest telefon.
4. **Fotografii și cereri de transfer** include imaginile complete și verificate, cererile pentru fragmente lipsă și cererile de original. Fragmentele individuale, confirmările de livrare, telemetria și pachetele de poziție nu declanșează alerte. Un text care conține coordonate rămâne un mesaj text.
5. Pentru **Ore de liniște**, alege două ore diferite. Poți scrie 2230 pentru 22:30. Intervalul folosește ora locală a telefonului și poate trece peste miezul nopții. De exemplu, pentru 22:00–07:00, alertele redevin permise la 07:00.
6. Apasă **Salvează**. Dacă Android blochează notificările, folosește **Setări de notificări Android**. Verifică și canalul de notificări Meshtastic, creat la prima alertă.

## Unde găsești mesajele

- În lista principală de conversații apare **Chat Meshtastic** când stația selectată este conectată. Numărul din dreapta arată totalul elementelor radio necitite din istoricul curent.
- Atingerea unei notificări deschide Chat Meshtastic. Dacă telefonul sau aplicația este blocată, deblochează dispozitivul și Messenger. Alege conversația din lista **Necitite**. Lista grupează separat nodurile și difuzările de pe fiecare canal. Numărul afișat la conversația selectată apare pe butonul **Marchează ca citite**.
- Apasă **Marchează ca citite** pentru a actualiza numai elementele din conversația afișată la acel moment. Operația este locală. Nu trimite o confirmare prin radio. Mesajele noi primite între timp rămân necitite.
- Dacă stația s-a deconectat, poți consulta istoricul criptat din **Deschide istoricul offline** sau **Setări → LoRa → Istoric radio**. Citirea arhivei nu modifică starea mesajelor. Pentru marcarea lor, reconectează stația.
- Mesajele din versiunile anterioare nu generează alerte la actualizare. Starea de citire se păstrează în aceeași arhivă locală criptată ca mesajele și fotografiile. Se aplică limitele de 100 de texte și 12 transferuri foto per stație. Ștergerea istoricului elimină și marcajele.

## Confidențialitate și baterie

Notificarea conține doar denumirea Meshtastic și un mesaj generic în limba sistemului. Aplicația cere Android să o ascundă pe ecranul blocat. Nu include nume, ID-uri radio, textul primit, coordonate sau imagini. Atingerea notificării nu selectează un destinatar și nu declanșează transmisii. Protecția mesajelor pe calea radio depinde în continuare de stație, firmware și canal.

Messenger permite cel mult o alertă radio la 30 de secunde cât timp procesul rulează. Notificarea nouă o înlocuiește pe cea anterioară. Nu sunt emise alerte retroactive la sfârșitul perioadei de liniște sau după reconectare. Mesajele rămân în istoric în limitele de stocare. Când Messenger este în prim-plan, folosește indicatorii din aplicație.

Pentru indicatorul de pe pagina principală, Messenger primește numărul de elemente necitite prin evenimentele existente ale stației. Nu citește periodic întreaga arhivă. Dacă Android închide serviciul, dacă oprești forțat aplicația sau dacă legătura cu stația cade, alertele în timp real pot lipsi. Această versiune nu adaugă un serviciu de retransmitere prin internet.

## Verificări și instalare

Testele folosesc stații și evenimente simulate. Au fost verificate filtrele de mesaje, intervalele peste miezul nopții, deduplicarea, integritatea fotografiilor, salvarea marcajelor după reconectare, deschiderea din notificare și consultarea arhivei fără pierderea textului început. Afișarea efectivă a notificărilor și autonomia pe telefoane și stații fizice rămân de verificat.

Pentru o probă fără internet, conectează două stații prin Bluetooth sau USB. Pe telefonul care primește, activează alertele directe și lasă Messenger în fundal. Trimite un text direct de pe celălalt nod, verifică notificarea și deschide conversația. Repetă proba cu orele de liniște active și verifică indicatorul de mesaje necitite.

Codul Android este 6506. Fă o copie de siguranță înainte de instalare. APK-ul folosește aceeași cheie de test ca 0.65.5. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează unele resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. [Detalii despre compilare](VERSIUNE-0.64.5.md) · [Fotografii prin Meshtastic](VERSIUNE-0.65.5.md)
