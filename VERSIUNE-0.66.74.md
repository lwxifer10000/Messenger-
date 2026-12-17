# Messenger 0.66.74 pentru Android 12+ ARM64

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.74/Messenger-v0.66.74-arm64-v8a.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.74/SHA256SUMS-0.66.74.txt) · [Verificări tehnice](AUDIT-0.66.74.md)

Versiune de test pentru telefoane și tablete Android 12 sau mai noi, cu procesor ARM64. Pachetul păstrează identificatorul și cheia de semnare din 0.66.73. Instalează peste versiunea anterioară, fără să dezinstalezi Messenger. Este recomandată o copie de siguranță criptată înainte de instalare.

## Cum actualizezi

1. Deschide **Setări → Actualizări → Verifică acum**.
2. Apasă **Actualizează** sau **Instalează**. Dacă Android cere permisiunea de a instala aplicații din această sursă, acord-o aplicației Messenger și revino.
3. Confirmă instalarea în Android. În setări ar trebui să apară versiunea **0.66.74**.

## Confirmări de citire

Activează **Setări → Securitate → Confirmări de citire** pe ambele telefoane. Opțiunea este oprită inițial. Două bife conturate arată livrarea. Două bife pline arată că destinatarul a deschis conversația și aplicația lui a confirmat citirea. Confirmările se aplică mesajelor noi din conversațiile individuale compatibile, prin SimpleX, Wi-Fi local și Bluetooth.

- Deschide chatul pe primul telefon, trimite un text și lasă conversația închisă pe celălalt telefon. După livrare apar cele două bife conturate.
- Deschide chatul pe celălalt telefon pentru a vedea bifele pline pe primul. Indicatorul reflectă vizibilitatea chatului, fără a garanta că persoana a parcurs fiecare rând.
- Un apel care acoperă chatul, blocarea aplicației și trecerea în fundal amână confirmarea. Dezactivarea opțiunii anulează confirmările încă în așteptare. Cele deja trimise rămân valabile.
- SMS, MMS, grupurile, ofertele de transfer direct și modul exclusiv radio nu trimit aceste confirmări.

[Rezultate și limite](AUDIT-0.66.74.md)
