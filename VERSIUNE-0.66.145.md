# Messenger 0.66.145 · Test

Android 12+ · ARM64 · 6745 · cheie de test

- La recuperarea mesajelor SimpleX, o înregistrare locală nevalidă nu mai anulează o copie de rezervă validă.
- Ștergerea conversației pregătește toate marcajele înainte de eliminarea mesajelor. Operația întreruptă după salvarea planului se reia la pornire.
- În apelurile de grup, participanții compatibili pot reconfirma prezența când întârzierea rețelei crește brusc. Cadrele vechi rămân filtrate.
- Semnalizarea apelurilor SimpleX are mai mult spațiu în timpul rafalelor de mesaje mici când stocarea este temporar indisponibilă. Rezerva din memorie rămâne limitată.
- Bluetooth și Wi-Fi Direct reiau verificările la activarea adaptorului relevant sau la acordarea permisiunilor necesare.
- Marcajele pentru mesajele șterse se grupează în până la 16 înregistrări criptate. Numărul amprentelor păstrate crește în continuare cu istoricul.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.
