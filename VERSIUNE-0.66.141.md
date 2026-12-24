# Messenger 0.66.141 · Test

Android 12+ · ARM64 · 6741 · cheie de test

- SimpleX poate procesa confirmări și apeluri la 128 de mesaje în așteptare. Mesajele suplimentare folosesc un jurnal local criptat. Dacă toate scrierile eșuează, preluarea se oprește la epuizarea rezervei. Închiderea procesului poate necesita retransmitere.
- După un conflict nou de nume, verificarea QR corectă permite reluarea comunicării. Conflictele vechi cu motiv necunoscut și dovezile de identitate eșuate rămân blocate.
- La revenirea în aplicație și sincronizare se reiau salvările în așteptare pentru contactele autorizate.
- Numărul de mesaje necitite și previzualizarea se refac după repornire inclusiv când conversația a fost citită între două salvări eșuate.
- În apelurile video de grup, cadrele întârziate anterioare ultimului semnal autentificat nu mai readuc imaginea expirată.
- Modul Economic limitează repornirile scanării Bluetooth la schimbări rapide între aplicații.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.
