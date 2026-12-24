# Messenger 0.66.139 · Test

Android 12+ · ARM64 · 6739 · cheie de test

- SimpleX reîncearcă local salvarea mesajelor autentificate când jurnalul este indisponibil temporar, cât timp procesul rămâne activ.
- În apelurile video de grup, camera se oprește după patru secunde fără cadre valide, pentru a evita afișarea unei imagini înghețate.
- Mesajele recuperate mai vechi decât previzualizarea sau cu aceeași oră refac contorul de necitite fără să înlocuiască mesajul mai nou.
- Bluetooth LE și Wi-Fi Direct verifică disponibilitatea înainte de pornire și răresc încercările după erori repetate.
- Panoul Briar suspendă actualizările vizuale când este ascuns sau aplicația trece în fundal.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.
