# Messenger 0.66.102 · Android ARM64 · 6702

Actualizați ambele telefoane pentru confirmarea criptată a salvării. Aplicația negociază această funcție cu fiecare contact. Versiunile vechi folosesc confirmările anterioare. Citirea mesajului rămâne o operațiune separată.

## Cele cinci corecții

1. Dacă primul mesaj ajunge înaintea acceptării invitației, aplicația poate reîncerca trimiterea. Pe ruta locală cu noua funcție activă, două bife necesită confirmarea salvării de către destinatar.
2. Creatorul grupului păstrează invitația pentru fiecare membru offline și reîncearcă transmiterea componenței grupului după reconectare, inclusiv după repornire.
3. Un mesaj nou poate readuce în listă o conversație ștearsă local. La pornire, aplicația verifică și mesajele primite care au rămas salvate fără o conversație vizibilă. Istoricul șters și mesajele care nu au fost salvate nu pot fi recuperate astfel.
4. Retragerea unui mesaj actualizează contorul de necitite și păstrează celelalte mesaje necitite.
5. Dacă refuzul unei invitații nu poate fi transmis, aplicația îl păstrează criptat în memorie și reîncearcă de până la 20 de ori la intervale de trei secunde. Închiderea procesului oprește încercările. Expeditorul poate relua cererea după zece minute.

## Verificare

Au trecut 1.167 de teste Flutter, inclusiv cele zece probe din audit și patru probe suplimentare. Am verificat semnătura APK și referința Android la SessionRecord.hasSenderChain. Pachetul folosește aceeași cheie locală de test ca versiunea 0.66.101.

Probele de livrare folosesc transport simulat. Pe două telefoane, testați acceptarea din radar urmată imediat de un mesaj, apoi crearea unui grup cu un membru offline. După reconectare verificați că mesajul apare o singură dată la destinatar și că expeditorul vede două bife. Repetați pe Wi-Fi și pe date mobile.
