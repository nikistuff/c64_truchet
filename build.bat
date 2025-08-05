@echo off
REM Set paths to compiler and Vice
setlocal 
set TASS64_PATH=..\..\64tass
set VICE_PATH=..\..\GTK3VICE-3.8-win64

%TASS64_PATH%\64tass.exe -a --list .\bin\%1.lst --vice-labels -l .\bin\%1.l -i .\src\%1.asm -o .\bin\%1.prg
if %ERRORLEVEL% == 0 (
    if "%~2" == "1" (
        REM Call Vice
        if not "%~3" == "" (
            %VICE_PATH%\bin\x64sc.exe  -initbreak %~3 .\bin\%1.prg
        ) else (
            %VICE_PATH%\bin\x64sc.exe .\bin\%1.prg
        ) 
    )        
)
