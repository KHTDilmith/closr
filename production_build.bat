@echo off
setlocal

set "PYTHON_EXE="

if exist "%LOCALAPPDATA%\Python\pythoncore-3.15-64\python.exe" (
    set "PYTHON_EXE=%LOCALAPPDATA%\Python\pythoncore-3.15-64\python.exe"
    goto :run
)

if exist "%LOCALAPPDATA%\Python\bin\python.exe" (
    set "PYTHON_EXE=%LOCALAPPDATA%\Python\bin\python.exe"
    goto :run
)

for /d %%D in ("%LOCALAPPDATA%\Programs\Python\Python*") do (
    if exist "%%D\python.exe" (
        set "PYTHON_EXE=%%D\python.exe"
        goto :run
    )
)

for /d %%D in ("C:\Python*") do (
    if exist "%%D\python.exe" (
        set "PYTHON_EXE=%%D\python.exe"
        goto :run
    )
)

python.exe -c "import sys" >nul 2>&1
if %ERRORLEVEL% equ 0 (
    set "PYTHON_EXE=python.exe"
    goto :run
)

echo [ERROR] Python 3.9+ was not found on this machine.
echo Please install Python from https://www.python.org/ or ensure it is in your PATH.
exit /b 1

:run
"%PYTHON_EXE%" "%~dp0production_build.py" %*
exit /b %ERRORLEVEL%
