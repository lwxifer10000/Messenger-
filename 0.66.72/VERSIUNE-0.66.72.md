# Messenger 0.66.72 pentru Android 12+ ARM64

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.72/Messenger-v0.66.72-arm64-v8a.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.72/SHA256SUMS-0.66.72.txt) · [Verificări tehnice](AUDIT-0.66.72.md)

Versiune de test pentru telefoane și tablete Android 12 sau mai noi, cu procesor ARM64. Pachetul păstrează identificatorul și cheia de semnare din 0.66.71. Instalează peste versiunea anterioară, fără să dezinstalezi Messenger. Este recomandată o copie de siguranță criptată înainte de instalare.

## Cum actualizezi

1. Deschide **Setări → Actualizări → Verifică acum**.
2. Apasă **Actualizează** sau **Instalează**. Dacă Android cere permisiunea de a instala aplicații din această sursă, acord-o aplicației Messenger și revino.
3. Confirmă instalarea în Android. În setări ar trebui să apară versiunea **0.66.72**.

Schimbările de interfață se aplică pe dispozitivul actualizat. Interlocutorul poate rămâne pe versiunea anterioară.

## Butoanele de apel

În apelul video găsești, de la stânga la dreapta, microfonul, difuzorul, camera, schimbarea camerei și închiderea apelului. O linie peste microfon sau cameră înseamnă că funcția este oprită. Difuzorul activ are fundal deschis. În timpul conectării camerei, poți apăsa din nou pe indicator pentru anulare.

<p>
  <img src="test/goldens/messenger-call72-dark.png" alt="Apel video cu difuzorul activ" width="270">
  <img src="test/goldens/messenger-audio72-dark.png" alt="Apel audio cu microfonul și camera oprite" width="270">
</p>

*Exemple generate în interfața Messenger cu participanți, imagini și valori FPS simulate.*

[Pictogramele de apel](lib/ui/components/signal_call_paths.dart) sunt adaptate din [Signal Android](https://github.com/signalapp/Signal-Android/tree/a5642218c72b961f98ebc60be5b2255c04f171cb), Signal Messenger, LLC și colaboratorii proiectului, sub licența AGPL-3.0-only.

## Ce poți verifica

- Primește un apel în timp ce ții telefonul pe orizontală. Butonul verde răspunde, iar cel roșu respinge apelul. Detaliile lungi ale apelului audio pot fi derulate separat.
- În timpul unui apel, oprește și pornește microfonul. Pictograma tăiată indică microfonul oprit. Verifică separat difuzorul.
- Pornește camera. Butonul cu două săgeți apare când camera este activă și permite schimbarea obiectivului. Butonul de oglindire din stânga jos a imaginii se aplică doar previzualizării proprii cu camera frontală.
- Pe dispozitivele compatibile, folosește butonul din stânga sus pentru modul **Imagine în imagine**. Disponibilitatea funcției depinde de Android și de permisiunile acordate.
