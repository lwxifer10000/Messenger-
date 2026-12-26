# Messenger 0.66.173

Android ARM64 · 6773 · Test

- Radarul și harta live primesc poziții locale de la Android la un interval solicitat de o secundă. Dacă există o măsurătoare recentă și precisă, poziția apare imediat. Prima încercare durează cel mult 12 secunde după acordarea permisiunilor.
- În Contacte, o apăsare lungă pe harta live readuce punctele în cadru. Indicatorul de localizare este animat.
- Atlasul permite descărcarea opțională a unei zone stradale OpenFreeMap cu date OpenStreetMap și zoom până la nivelul 20. Furnizorul vede IP-ul și zona la descărcare. Harta de bază funcționează offline. În profilul de confidențialitate maximă se folosesc doar date locale.
- Cardurile de locație disting punctele alese manual de pozițiile GPS și afișează precizia disponibilă. Setările sunt regrupate.
- Transportul Tor gestionează separat procesul de conectare și starea punților.

## Limite

Precizia și viteza localizării depind de telefon și semnal. Atlasul păstrează o singură zonă detaliată criptată. Detaliile disponibile variază în funcție de acoperirea OpenStreetMap. Conectarea prin toate tipurile de punți Tor și interoperabilitatea completă cu Briar nu sunt confirmate. Versiunea păstrează statutul de test.
