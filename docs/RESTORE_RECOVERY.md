# Restaurarea pe alt telefon Android

1. Pe telefonul vechi, creează o copie criptată recentă. Păstrează separat codul de recuperare de 30 de cifre.
2. Transferă fișierul pe telefonul nou. Păstrează originalul până când verifici conversațiile și atașamentele importate.
3. Alege restaurarea la configurarea inițială sau din Setări → Copii de siguranță și restaurare. Selectează fișierul și introdu codul. Importul reușit înlocuiește profilul local. Dacă telefonul are deja date utile, fă întâi o copie separată.
4. După import, verifică identitatea și istoricul. Alege din nou dosarul pentru copii automate. Sesiunile de comunicație se reînnoiesc pe dispozitivul nou.

## Ce se întâmplă la o întrerupere

Arhiva este verificată separat. Telefonul verifică dacă poate reciti prin Android Keystore cheia bazei de date și secretul pentru copii. Baza temporară, profilul anterior și datele importate necesită spațiu liber simultan.

Înainte de confirmarea internă, aplicația păstrează tabela anterioară, identitatea locală și preferințele cheilor. La o eroare revine la profilul anterior. Dacă procesul este oprit, recuperarea se reia la prima accesare a stocării. Dacă recuperarea nu poate termina, aplicația păstrează profilul acoperit. Eliberează spațiu și redeschide aplicația fără să ștergi datele acesteia.

După deschiderea locală a profilului, confirmarea SQLite elimină istoricul anterior și înregistrează decizia. Dacă scrierea preferințelor se întrerupe, aplicația finalizează importul la repornire. Problemele de conectare ulterioare nu anulează importul.

## Verificări înainte de publicare

Testele Flutter acoperă coordonarea etapelor și amânarea pornirii transporturilor. Testele JVM verifică arhiva și schimbarea directoarelor de identitate. Comanda `python3 tool/check_restore_journal.py` verifică instrucțiunile SQL cu date sintetice și tranzacții întrerupte.

Pe două telefoane Android trebuie verificate importul la prima pornire și peste un profil existent, codul greșit, fișierul incomplet, spațiul insuficient și oprirea procesului înainte și după confirmare. După repornire se verifică identitatea, atașamentele, livrarea în ambele sensuri și crearea unei noi copii.
