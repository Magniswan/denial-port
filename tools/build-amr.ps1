param(
    [string]$ToolchainRoot = 'D:\CodexWork\flutter-rk3562\tools',
    [string]$Sdk = "$env:USERPROFILE\.agents\skills\haasui-falcon-app\templates\jsapi\iot-miniapp-sdk",
    [string]$Distro = 'QtBuild-24.04',
    [string]$CompositorCandidate = (Join-Path $PSScriptRoot '../dist/deniald-panel-candidate'),
    [string]$ShellCandidate = (Join-Path $PSScriptRoot '../dist/denial-shell-linux-candidate.so'),
    [string]$CompositorSource = (Join-Path $PSScriptRoot '../../denial'),
    [ValidateSet('All','Desktop','Launcher')][string]$Target = 'All',
    [string]$LauncherAbi = 'falcon-aarch64-glibc'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$project = Join-Path $root 'amr'
$dist = Join-Path $root 'dist'
if ($Target -eq 'Launcher') {
    & "$PSScriptRoot/build-launcher.ps1" -ToolchainRoot $ToolchainRoot -Sdk $Sdk -Distro $Distro -LauncherAbi $LauncherAbi
    return
}
$toolchain = Join-Path $ToolchainRoot 'aarch64--glibc--stable-2018.11-1/bin'

function LinuxPath([string]$path) {
    $path = [IO.Path]::GetFullPath($path)
    if ($path -notmatch '^([A-Za-z]):\\(.*)$') { throw "Cannot map path $path" }
    return ('/mnt/' + $Matches[1].ToLowerInvariant() + '/' + $Matches[2].Replace('\','/'))
}

$profilePath = Join-Path $root 'catalog/profiles/rk3562-orange-v10.json'
$desktopVersion = (Get-Content -Raw -LiteralPath $profilePath -Encoding UTF8 | ConvertFrom-Json).version
$program = Join-Path $root "build/orange-program-$desktopVersion"
if (-not $CompositorCandidate -or -not (Test-Path -LiteralPath $CompositorCandidate -PathType Leaf)) {
    throw 'Build the visible-panel compositor candidate before packaging this version'
}
if (-not (Test-Path -LiteralPath $ShellCandidate -PathType Leaf)) {
    throw 'Build the Denial ARM64 shell AOT candidate before packaging this version'
}
$archive = "$dist/denial-rk3562-arm64-probe.tar.gz"
$expectedHash = (Get-Content -LiteralPath "$dist/delivery/SHA256SUMS" -Raw).Trim().Split(' ')[0]
if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $expectedHash) {
    throw 'Denial runtime archive checksum mismatch'
}

[void](New-Item -ItemType Directory -Path "$program/mali","$program/settings-gpu" -Force)
& wsl.exe -d $Distro -- sh (LinuxPath "$root/tools/build-settings-gpu.sh")
if ($LASTEXITCODE -ne 0) { throw 'Settings GPU bridge build failed' }
Copy-Item -LiteralPath "$dist/settings-gpu/libEGL.so.1" -Destination "$program/settings-gpu/libEGL.so.1" -Force
# Falcon's asset packer does not preserve symlinks.
Copy-Item -LiteralPath "$dist/settings-gpu/libEGL.so.1" -Destination "$program/settings-gpu/libwayland-egl.so.1" -Force
Copy-Item -LiteralPath "$project/run-denial.sh","$project/fonts.conf","$project/flutter-gpu.sha256","$project/touch-runtime.sh","$project/panel-profile.awk","$project/audio-runtime.sh","$project/pipewire-runtime.sh","$project/bluetooth-runtime.sh","$project/desktop-runtime.sh","$project/desktop-app.sh" -Destination $program -Force
Copy-Item -LiteralPath "$project/denial-command.sh","$project/pen-hardware.sh","$project/pen-system.sh","$project/pen-wifi.sh" -Destination $program -Force
Copy-Item -LiteralPath "$project/session-fonts.sh" -Destination $program -Force
Copy-Item -LiteralPath "$project/diagnostic-runtime.sh" -Destination $program -Force
Copy-Item -LiteralPath $ShellCandidate -Destination "$program/denial-shell-aot.so" -Force

Copy-Item -LiteralPath "$dist/delivery/denial-flutter-engine-source-lock.json" -Destination $program -Force
$sourcesHtml = Get-Content -LiteralPath "$dist/delivery/index.html" -Raw -Encoding UTF8
$sourcesHtml = [regex]::Replace($sourcesHtml, '<a href="(?:denial-rk3562-arm64-probe\.tar\.gz|SHA256SUMS)">[^<]*</a>', '')
$sourcesHtml = [regex]::Replace($sourcesHtml, '<li><a href="denial-rk3562-packaging-source\.zip">[^<]*</a></li>\r?\n?', '')
[IO.File]::WriteAllText("$program/sources.html", $sourcesHtml, [Text.UTF8Encoding]::new($false))

$candidateEntries = @('deniald', 'denial-compositor-source.zip', 'denial-compositor-candidate.json', 'denial-rk3562-packaging-source.zip')
foreach ($entry in $candidateEntries) {
    $old = Join-Path $program $entry
    if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Force }
}
if ($CompositorCandidate) {
    $sourceStatus = & git -C $CompositorSource status --porcelain
    if ($LASTEXITCODE -ne 0) { throw 'Cannot read compositor source status' }
    $sourceSha = & git -C $CompositorSource rev-parse HEAD
    if ($LASTEXITCODE -ne 0) { throw 'Cannot identify compositor source' }
    Copy-Item -LiteralPath $CompositorCandidate -Destination "$program/deniald" -Force
    # Shell-only port changes may be uncommitted. Archive the actual checkout
    # so the supplied source matches the AOT candidate, and mark the base dirty.
    & python "$PSScriptRoot/package-launcher-source.py" $CompositorSource "$program/denial-compositor-source.zip"
    if ($LASTEXITCODE -ne 0) { throw 'Could not package compositor source' }
    $candidate = [ordered]@{
        kind = 'RK3562 experimental compositor and shell'
        sourceCommit = $sourceSha.Trim()
        sourceDirty = [bool]$sourceStatus
        binarySha256 = (Get-FileHash -LiteralPath "$program/deniald" -Algorithm SHA256).Hash.ToLowerInvariant()
        sourceSha256 = (Get-FileHash -LiteralPath "$program/denial-compositor-source.zip" -Algorithm SHA256).Hash.ToLowerInvariant()
        shellSha256 = (Get-FileHash -LiteralPath "$program/denial-shell-aot.so" -Algorithm SHA256).Hash.ToLowerInvariant()
        keyboardBlackScreen = 'Pending diagnosis on the affected device'
    }
    [IO.File]::WriteAllText("$program/denial-compositor-candidate.json", ($candidate | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
    [IO.File]::AppendAllText("$program/sources.html", '<p>RK3562 experimental compositor candidate <a href="denial-compositor-source.zip">Complete modified source</a> <a href="denial-compositor-candidate.json">Commit and checksums</a></p>', [Text.UTF8Encoding]::new($false))
}

$compiler = (LinuxPath $toolchain) + '/aarch64-buildroot-linux-gnu-gcc'
& wsl.exe -d $Distro -- $compiler -std=gnu11 -O2 -Wall -Wextra -Werror (LinuxPath "$project/wpa-set-psk.c") -o (LinuxPath "$program/wpa-set-psk")
if ($LASTEXITCODE -ne 0) { throw 'Denial Wi-Fi control helper build failed' }

$waylandLibrary = LinuxPath "$dist/runtime/system/usr/lib/aarch64-linux-gnu/libwayland-client.so.0"
$eglCheck = LinuxPath "$program/settings-egl-check"
$waylandHeaders = LinuxPath "$root/build/wayland-headers"
& wsl.exe -d $Distro -- mkdir -p $waylandHeaders
if ($LASTEXITCODE -ne 0) { throw 'Could not prepare Wayland headers' }
& wsl.exe -d $Distro -- cp /usr/include/wayland-client.h /usr/include/wayland-client-core.h /usr/include/wayland-client-protocol.h /usr/include/wayland-util.h /usr/include/wayland-version.h $waylandHeaders
if ($LASTEXITCODE -ne 0) { throw 'Wayland development headers are required in the build distro' }
& wsl.exe -d $Distro -- $compiler -std=gnu11 -O2 -Wall -Wextra -Werror "-I$waylandHeaders" (LinuxPath "$project/settings-egl-check.c") $waylandLibrary '-Wl,--allow-shlib-undefined' -ldl -o $eglCheck
if ($LASTEXITCODE -ne 0) { throw 'Settings Wayland EGL probe build failed' }

$cxx = (LinuxPath $toolchain) + '/aarch64-buildroot-linux-gnu-g++'
$supervisor = LinuxPath "$program/display-session"
& python "$root/catalog/profile_catalog.py" $LauncherAbi $program --device rk3562-orange-v10
if ($LASTEXITCODE -ne 0) { throw 'Invalid device profile' }
& wsl.exe -d $Distro -- $cxx -include (LinuxPath "$program/device-profile.h") -std=c++11 -O2 -Wall -Wextra -Werror -static-libstdc++ -static-libgcc (LinuxPath "$project/display-session.cpp") -o $supervisor
if ($LASTEXITCODE -ne 0) { throw 'Denial display supervisor build failed' }

Remove-Item -LiteralPath "$program/device-profile.h"
$maliLink = LinuxPath (Join-Path (Split-Path $ToolchainRoot) 'device-package/payload/mali')
$eglShim = LinuxPath "$program/mali/libEGL.so.1"
& wsl.exe -d $Distro -- $compiler -O2 -Wall -Wextra -Werror -fPIC -shared '-Wl,-Bsymbolic-functions' '-Wl,-soname,libEGL.so.1' '-Wl,--no-as-needed' "-L$maliLink" (LinuxPath "$project/mali-egl.c") '-l:libmali_hook.so.1' '-l:libmali.so.1' -ldl -pthread -o $eglShim
if ($LASTEXITCODE -ne 0) { throw 'Mali EGL fence adapter build failed' }

& wsl.exe -d $Distro -- $compiler -std=gnu11 -O2 -Wall -Wextra -Werror '-I/opt/denial-ui-build/flutter/engine/src/flutter/shell/platform/embedder' (LinuxPath "$project/aot-check.c") -ldl -o (LinuxPath "$program/aot-check")
if ($LASTEXITCODE -ne 0) { throw 'AOT compatibility checker build failed' }
& wsl.exe -d $Distro -- sh (LinuxPath "$root/tools/check-shell.sh") (LinuxPath $ShellCandidate) (LinuxPath "$program/aot-check")
if ($LASTEXITCODE -ne 0) { throw 'Shell cannot create a root isolate with the packaged Linux engine' }
$programArchive = "$root/build/orange-program-$desktopVersion.tar.gz"
& python "$PSScriptRoot/package-program.py" $program $programArchive $profilePath
if ($LASTEXITCODE -ne 0) { throw 'Program packaging failed' }
& wsl.exe -d $Distro -- python3 (LinuxPath "$PSScriptRoot/package-online.py") $desktopVersion (LinuxPath $programArchive)
if ($LASTEXITCODE -ne 0) { throw 'Component packaging failed' }
if ($Target -eq 'All') {
    & "$PSScriptRoot/build-launcher.ps1" -ToolchainRoot $ToolchainRoot -Sdk $Sdk -Distro $Distro -LauncherAbi $LauncherAbi
}
