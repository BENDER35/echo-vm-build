@echo off
rem Lanzador Windows para echo vm build (delega en el .ps1 de esta carpeta)
setlocal
powershell -ExecutionPolicy Bypass -File "%~dp0echo-vm-build.ps1" %*
exit /b %ERRORLEVEL%
