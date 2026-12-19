@echo off
rem Build Maya's HIP engines on Windows without any download (see offline\README.md, step 6).
rem   maya            Qwen3.8-Flash-Next (and the other models of the main engine)
rem   maya-nemochonk  Mistral 5 Nano (NemoChonk-Nano-95B-A7B)
rem
rem Usage:  offline\build-maya-hip.bat [targets...]        (default: maya maya-nemochonk)
rem
rem Settings (environment variables, all optional except one of MAYA_ROCM_ROOT / ROCM_VENV):
rem   MAYA_ROCM_ROOT  ROCm SDK root: the folder that holds bin\ and lib\llvm\bin\clang++.exe
rem   ROCM_VENV       a Python venv with AMD's rocm[libraries,devel,device-...] wheels; its rocm-sdk.exe names the root
rem   MAYA_ARCHS      GPU architectures, semicolon list                       (default gfx1201 = RX 9070 / 9070 XT)
rem   MAYA_GGML_DIR   llama.cpp checkout at the commit Maya pins               (default <repo>\third_party\llama.cpp)
rem   BUILD_DIR       build folder                                             (default <repo>\build-hip)
rem   MAYA_JOBS       parallel compile jobs                                    (default 8)
rem   MAYA_NINJA      ninja.exe, if Visual Studio's environment does not put one on PATH
rem
rem What keeps it offline: MAYA_GGML_DIR replaces CMake's FetchContent of llama.cpp, ROCm is only read (rocm-sdk
rem is not asked to install anything), and nothing calls pip.  The CMake flags are those of maya.py's
rem compile_engine_hip.
setlocal EnableDelayedExpansion
for %%I in ("%~dp0..") do set "SRC=%%~fI"
if not defined MAYA_ARCHS set "MAYA_ARCHS=gfx1201"
if not defined MAYA_GGML_DIR set "MAYA_GGML_DIR=%SRC%\third_party\llama.cpp"
if not defined BUILD_DIR set "BUILD_DIR=%SRC%\build-hip"
if not defined MAYA_JOBS set "MAYA_JOBS=8"

rem --- ROCm SDK ---
if not defined MAYA_ROCM_ROOT if defined ROCM_VENV (
  for /f "delims=" %%R in ('"%ROCM_VENV%\Scripts\rocm-sdk.exe" path --root') do set "MAYA_ROCM_ROOT=%%R"
)
if not defined MAYA_ROCM_ROOT (echo Set MAYA_ROCM_ROOT to the ROCm SDK root, or ROCM_VENV to the venv that holds it & exit /b 1)
if not exist "%MAYA_ROCM_ROOT%\lib\llvm\bin\clang++.exe" (echo No ROCm compiler in "%MAYA_ROCM_ROOT%\lib\llvm\bin" & exit /b 1)
set "ROCM=%MAYA_ROCM_ROOT%"
set "ROCM_F=%ROCM:\=/%"

rem --- llama.cpp at the pinned commit ---
set "PIN="
if exist "%SRC%\third_party\ggml\VERSION.txt" for /f "usebackq tokens=1" %%C in ("%SRC%\third_party\ggml\VERSION.txt") do if not defined PIN set "PIN=%%C"
if not exist "%MAYA_GGML_DIR%\ggml\CMakeLists.txt" (echo No llama.cpp checkout in "%MAYA_GGML_DIR%": see offline\README.md, step 3 & exit /b 1)
if defined PIN if exist "%MAYA_GGML_DIR%\.git" (
  set "HAVE="
  for /f "delims=" %%H in ('git -C "%MAYA_GGML_DIR%" rev-parse HEAD') do set "HAVE=%%H"
  if /i not "!HAVE!"=="%PIN%" (echo llama.cpp is at !HAVE!, Maya pins %PIN% & exit /b 1)
  echo llama.cpp: %PIN% ^(the pinned commit^)
)
set "GGML_F=%MAYA_GGML_DIR:\=/%"

rem --- Visual Studio (MSVC headers and linker, CMake, Ninja) ---
set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
set "VS="
if exist "%VSWHERE%" for /f "delims=" %%V in ('"%VSWHERE%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath') do set "VS=%%V"
if not defined VS (echo Visual Studio or its Build Tools with the C++ workload are needed & exit /b 1)
call "%VS%\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
if not defined MAYA_NINJA for /f "delims=" %%N in ('where ninja 2^>nul') do if not defined MAYA_NINJA set "MAYA_NINJA=%%N"
if not defined MAYA_NINJA (echo ninja.exe was not found: install Visual Studio's "C++ CMake tools for Windows" or set MAYA_NINJA & exit /b 1)
set "NINJA_F=%MAYA_NINJA:\=/%"

set "HIP_PLATFORM=amd"
set "HIP_PATH=%ROCM%"
set "ROCM_PATH=%ROCM%"
set "HIP_DEVICE_LIB_PATH=%ROCM%\lib\llvm\amdgcn\bitcode"
set "PATH=%ROCM%\bin;%ROCM%\lib\llvm\bin;%PATH%"

if not exist "%BUILD_DIR%\build.ninja" (
  cmake -G Ninja "-DCMAKE_MAKE_PROGRAM=%NINJA_F%" ^
    "-DCMAKE_C_COMPILER=%ROCM_F%/lib/llvm/bin/clang.exe" "-DCMAKE_CXX_COMPILER=%ROCM_F%/lib/llvm/bin/clang++.exe" ^
    "-DCMAKE_HIP_COMPILER=%ROCM_F%/lib/llvm/bin/clang++.exe" "-DCMAKE_HIP_COMPILER_ROCM_ROOT=%ROCM_F%" ^
    "-DCMAKE_HIP_FLAGS=--rocm-path=%ROCM_F% --rocm-device-lib-path=%ROCM_F%/lib/llvm/amdgcn/bitcode" ^
    "-DCMAKE_PREFIX_PATH=%ROCM_F%" -DMAYA_PORTABLE=ON ^
    -S "%SRC%" -B "%BUILD_DIR%" -DCMAKE_BUILD_TYPE=Release ^
    -DMAYA_ENABLE_HIP=ON -DMAYA_ENABLE_CUDA=OFF -DMAYA_PREFILL_MMQ=ON -DMAYA_NATIVE_EXPERTS=ON -DMAYA_BUILD_TESTS=OFF ^
    "-DCMAKE_HIP_ARCHITECTURES=%MAYA_ARCHS%" "-DQ4_HIP_ARCHITECTURES=%MAYA_ARCHS%" ^
    "-DMAYA_GGML_DIR=%GGML_F%" || exit /b 1
)
if "%~1"=="" (set "TARGETS=maya maya-nemochonk") else (set "TARGETS=%*")
cmake --build "%BUILD_DIR%" --target %TARGETS% -j %MAYA_JOBS% || exit /b 1
echo.
echo BUILD OK: %BUILD_DIR%  (targets: %TARGETS%)
endlocal
