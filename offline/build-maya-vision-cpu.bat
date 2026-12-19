@echo off
rem Build maya-vision (llama.cpp's mtmd at the pinned commit, with Maya's patches) for the CPU only, without any
rem download: no GPU backend, no curl, llama.cpp from the local checkout.  Optional: only Qwen3.8-Flash-Next reads
rem pictures through it.  See offline\README.md, step 6.
rem
rem Settings (environment variables, optional):
rem   MAYA_GGML_DIR   llama.cpp checkout at the commit Maya pins   (default <repo>\third_party\llama.cpp)
rem   BUILD_DIR       build folder                                 (default <repo>\build-vision)
rem   MAYA_JOBS       parallel compile jobs                        (default 8)
rem   MAYA_NINJA      ninja.exe, if Visual Studio's environment does not put one on PATH
setlocal EnableDelayedExpansion
for %%I in ("%~dp0..") do set "SRC=%%~fI"
if not defined MAYA_GGML_DIR set "MAYA_GGML_DIR=%SRC%\third_party\llama.cpp"
if not defined BUILD_DIR set "BUILD_DIR=%SRC%\build-vision"
if not defined MAYA_JOBS set "MAYA_JOBS=8"
if not exist "%MAYA_GGML_DIR%\tools\mtmd" (echo No llama.cpp checkout in "%MAYA_GGML_DIR%": see offline\README.md, step 3 & exit /b 1)
set "GGML_F=%MAYA_GGML_DIR:\=/%"

set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
set "VS="
if exist "%VSWHERE%" for /f "delims=" %%V in ('"%VSWHERE%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath') do set "VS=%%V"
if not defined VS (echo Visual Studio or its Build Tools with the C++ workload are needed & exit /b 1)
call "%VS%\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
if not defined MAYA_NINJA for /f "delims=" %%N in ('where ninja 2^>nul') do if not defined MAYA_NINJA set "MAYA_NINJA=%%N"
if not defined MAYA_NINJA (echo ninja.exe was not found: install Visual Studio's "C++ CMake tools for Windows" or set MAYA_NINJA & exit /b 1)
set "NINJA_F=%MAYA_NINJA:\=/%"

if not exist "%BUILD_DIR%\build.ninja" (
  cmake -G Ninja "-DCMAKE_MAKE_PROGRAM=%NINJA_F%" -S "%SRC%\tools\vision" -B "%BUILD_DIR%" -DCMAKE_BUILD_TYPE=Release ^
    "-DLLAMA_DIR=%GGML_F%" -DMAYA_VISION_CUDA=OFF -DMAYA_VISION_HIP=OFF || exit /b 1
)
cmake --build "%BUILD_DIR%" --target maya-vision -j %MAYA_JOBS% || exit /b 1
echo.
echo BUILD OK: %BUILD_DIR%\bin\maya-vision.exe
endlocal
