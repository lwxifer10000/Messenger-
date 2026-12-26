# Messenger 0.66.175

Android ARM64 · 6775 · Test

- La revenirea în aplicație sau la schimbarea rețelei, o citire Nostr aflată în curs păstrează cererea de sincronizare.
- Nostr continuă verificarea istoricului când cursorul avansează chiar dacă o pagină conține doar evenimente deja procesate. Se limitează numărul de pagini și timpul pentru începerea unei noi citiri.
- Apelurile directe confirmă semnalizarea după ce WebRTC aplică descrierea primită. Închiderea sau expirarea anulează confirmarea în așteptare.
- Radarul și harta țin cont de vechimea măsurătorilor GPS primite de la Android.
- Dacă serviciul de partajare pornește lent, vizualizarea locală rapidă reîncearcă de până la patru ori cât timp ecranul rămâne activ.
- În modul tuturor locațiilor live, radarul suspendă localizarea proprie când dispare ultimul contact și o reia când apare o locație activă.
- Descărcarea hărții stradale are progres pe segmente, anulare manuală și o limită totală de 60 de secunde pentru transfer. Zona anterioară se păstrează dacă descărcarea eșuează.
- Linia traseului evită redesenarea când punctele și stilul rămân identice.

## Limite

Precizia și viteza localizării depind de telefon și semnal. Atlasul păstrează o singură zonă detaliată criptată. Detaliile disponibile variază în funcție de acoperirea OpenStreetMap. Conectarea prin toate tipurile de punți Tor și interoperabilitatea completă cu Briar nu sunt confirmate. Versiunea păstrează statutul de test.
