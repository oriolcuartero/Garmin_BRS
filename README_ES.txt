BRS Garmin corregido
=====================

Contenido:

- Demo/  -> versión gratuita / BASIC
- Pro/   -> versión PRO / pago
- .vscode/tasks.json -> tareas para compilar desde VS Code
- compile_demo.ps1, compile_pro.ps1, compile_all.ps1 -> scripts de compilación

Antes de compilar:

1. Abre esta carpeta raíz en VS Code.
2. Genera tu developer key:
   Ctrl + Shift + P -> Monkey C: Generate a Developer Key
3. Guarda la clave exactamente como:
   developer_key.der
   en la raíz de esta carpeta, al mismo nivel que compile_all.ps1.
4. Asegúrate de tener descargado un dispositivo en Garmin SDK Manager.
   Tu dispositivo actual parece ser: approachs50.

Compilar desde VS Code:

1. Ctrl + Shift + P
2. Tasks: Run Task
3. Elige una de estas opciones:
   - Compile BRS Demo
   - Compile BRS Pro
   - Compile BRS Demo + Pro
4. Cuando pida Device target, escribe:
   approachs50

Compilar desde terminal PowerShell:

./compile_demo.ps1 -Device approachs50
./compile_pro.ps1 -Device approachs50
./compile_all.ps1 -Device approachs50

Archivos generados:

Demo/bin/BRSDemoField.prg
Pro/bin/BRSProField.prg

Notas:

- No he incluido developer_key.der porque debe ser tuya.
- Los manifest ya coinciden con las clases:
  BRSDemoField -> Demo/source/BRSDemoField.mc
  BRSProField  -> Pro/source/BRSProField.mc
- Los settings ya están separados:
  Demo/resources/settings/settings.xml
  Pro/resources/settings/settings.xml
