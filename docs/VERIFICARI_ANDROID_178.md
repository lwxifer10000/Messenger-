# Messenger · verificări înainte de publicare

Baza este 0.66.177. Modificările sunt locale. Pentru fiecare probă notează modelul, versiunea Android, versiunea aplicației, profilul de securitate, durata și rezultatul observat. Folosește conturi de laborator și dispozitive cu acordul participanților. Evită coordonate reale, coduri de recuperare și mesaje personale în rapoarte.

## Consum și livrare

Pe fiecare telefon, măsoară întâi repausul fără partajare, apoi repetă cu aceeași rețea și Live Location activă. Fă o probă separată pentru apeluri. Nu reseta statisticile sistemului. Comenzile citesc doar starea dispozitivului și a pachetului instalat.

```sh
python3 tool/android_observation.py --serial "$SERIAL" > start.json
# Deconectează USB, efectuează proba, reconectează același telefon.
python3 tool/android_observation.py --serial "$SERIAL" > final.json
python3 tool/android_observation.py --compare start.json final.json
```

Contorul măsoară întregul telefon. Încărcarea în timpul probei alterează rezultatele. Starea Doze dintr-un instantaneu nu dovedește timpul petrecut în Doze. Măsoară separat livrarea după repaus natural, după repornire și prima deblocare, după întreruperea internetului și după revenirea din economisirea energiei. Verifică mesajele pe ambele telefoane, inclusiv confirmările și lipsa duplicatelor, cu SimpleX disponibil și cu rezerva Nostr activată. Repetă pe Samsung, Pixel, Xiaomi și OnePlus, inclusiv un interval de 24–72 h.

## Apeluri și localizare

- În apeluri audio și video, directe și de grup, schimbă Wi-Fi cu 4G/5G și invers, apoi Wi-Fi Direct și Bluetooth cu internetul. Notează separat durata tăcerii, blocarea imaginii, revenirea și eventualele terminări de apel. Verifică și restricțiile de transport pentru fiecare participant.
- Cu ecranul stins, verifică actualizarea poziției pe celălalt telefon, expirarea la termen, oprirea manuală și comportamentul după pierderea permisiunii GPS. Compară aceeași poziție și vechimea ei în chat, hartă și radar. Repetă fără semnal GPS și la revenirea în aer liber.
- Salvează trei zone în Setări, dintre care două se suprapun. Repornește fără internet. Verifică cea de-a patra descărcare blocată, actualizarea unei zone și ștergerea separată. Repetă după o actualizare de la versiunea cu o singură zonă.

## Transporturi și restaurare

- Verifică separat fiecare punte Tor publică pe Android. Confirmă conectarea și schimbul bidirecțional Onion, apoi reconectarea. Nu include liniile private ale punților în raport.
- Folosește și aplicația oficială Briar pe alt dispozitiv. Verifică invitații, mesaje, fotografii, grup cu mai mulți invitați, reconectare și confirmări. Notează explicit tipurile de fișiere incompatibile.
- Pe un al doilea telefon de test restaurează copia criptată, apoi verifică revenirea la datele anterioare după întreruperea unui import. Verifică rolurile cu un membru offline și un conflict de identitate. Recuperarea administratorului necesită încă toți ceilalți membri și minimum două confirmări.
- Separat, verifică certificatul acceptat de instalațiile existente, continuitatea actualizării și concluziile auditului independent înainte de publicare.
