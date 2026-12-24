# Messenger 0.66.142 · Test

Android 12+ · ARM64 · 6742 · cheie de test

- SimpleX salvează local mesajele într-o zonă de recuperare criptată dacă jurnalul principal refuză scrierea. Confirmările și apelurile pot continua și la 129 de mesaje în așteptare dacă zona de recuperare permite scrierea.
- După repornire, Messenger reia salvările din această zonă chiar dacă expeditorul nu mai este online. Dacă toate scrierile eșuează, memoria rămâne limitată și poate fi necesară retransmiterea.
- Citirea unei conversații actualizează și informația de recuperare când salvarea metadatelor eșuează.
- După o întrerupere totală în apelurile de grup, reluarea imaginii expirate așteaptă un semnal autentificat mai nou.
- Verificarea de proximitate semnalează conflictele nerezolvate. Pentru contactele vechi verificate anterior prin QR, reverificarea explicită a aceleiași identități poate rezolva un conflict fără motiv salvat. Dovezile eșuate rămân blocate.
- Modul Economic limitează repornirile anunțurilor Bluetooth când treci des între aplicații.
- Testul de recuperare distinge mesajul urmărit de confirmările altor mesaje.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.
