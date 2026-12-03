param(
    [string]$ToolchainRoot = 'D:\CodexWork\flutter-rk3562\tools',
    [string]$Sdk = "$env:USERPROFILE\.agents\skills\haasui-falcon-app\templates\jsapi\iot-miniapp-sdk",
    [string]$Distro = 'QtBuild-24.04',
    [string]$CompositorCandidate = (Join-Path $PSScriptRoot '../dist/deniald-panel-candidate'),
    [string]$ShellCandidate = (Join-Path $PSScriptRoot '../dist/denial-shell-aot.so'),
    [string]$CompositorSource = (Join-Path $PSScriptRoot '../../denial')
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$project = Join-Path $root 'amr'
$stage = Join-Path $root 'build/amr'
$dist = Join-Path $root 'dist'
$node = Join-Path $ToolchainRoot 'node-v18.20.8-win-x64/node.exe'
$cliRoot = Join-Path $env:APPDATA 'npm/node_modules/aiot-vue-cli'
$toolchain = Join-Path $ToolchainRoot 'aarch64--glibc--stable-2018.11-1/bin'

function LinuxPath([string]$path) {
    $path = [IO.Path]::GetFullPath($path)
    if ($path -notmatch '^([A-Za-z]):\\(.*)$') { throw "Cannot map path $path" }
    return ('/mnt/' + $Matches[1].ToLowerInvariant() + '/' + $Matches[2].Replace('\','/'))
}

$package = Get-Content -LiteralPath "$project/package.json" -Raw -Encoding UTF8 | ConvertFrom-Json
$cliVersion = (Get-Content -LiteralPath "$cliRoot/package.json" -Raw -Encoding UTF8 | ConvertFrom-Json).version
if ($cliVersion -ne $package.devDependencies.'aiot-vue-cli') { throw 'Unexpected Falcon CLI version' }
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

[void](New-Item -ItemType Directory -Path $stage,"$stage/assets/mali","$stage/assets/settings-gpu","$stage/libs" -Force)
& wsl.exe -d $Distro -- sh (LinuxPath "$root/tools/build-settings-gpu.sh")
if ($LASTEXITCODE -ne 0) { throw 'Settings GPU bridge build failed' }
Copy-Item -LiteralPath "$dist/settings-gpu/libEGL.so.1" -Destination "$stage/assets/settings-gpu/libEGL.so.1" -Force
# Falcon's asset packer does not preserve symlinks.
Copy-Item -LiteralPath "$dist/settings-gpu/libEGL.so.1" -Destination "$stage/assets/settings-gpu/libwayland-egl.so.1" -Force
Copy-Item -LiteralPath "$project/src" -Destination $stage -Recurse -Force
Copy-Item -LiteralPath "$project/package.json" -Destination $stage -Force
Copy-Item -LiteralPath "$project/run-denial.sh","$project/fonts.conf","$project/flutter-gpu.sha256","$project/touch-runtime.sh","$project/panel-profile.awk","$project/audio-runtime.sh","$project/bluetooth-runtime.sh","$project/desktop-runtime.sh","$project/desktop-app.sh" -Destination "$stage/assets" -Force
Copy-Item -LiteralPath "$project/denial-command.sh","$project/pen-hardware.sh","$project/pen-system.sh" -Destination "$stage/assets" -Force
Copy-Item -LiteralPath $ShellCandidate -Destination "$stage/assets/denial-shell-aot.so" -Force
Copy-Item -LiteralPath $archive -Destination "$stage/assets/denial-runtime.tar.gz" -Force
Copy-Item -LiteralPath "$dist/delivery/denial-flutter-engine-source-lock.json" -Destination "$stage/assets" -Force
$sourcesHtml = Get-Content -LiteralPath "$dist/delivery/index.html" -Raw -Encoding UTF8
$sourcesHtml = [regex]::Replace($sourcesHtml, '<a href="(?:denial-rk3562-arm64-probe\.tar\.gz|SHA256SUMS)">[^<]*</a>', '')
[IO.File]::WriteAllText("$stage/assets/sources.html", $sourcesHtml, [Text.UTF8Encoding]::new($false))
& git -C $root archive --format=zip "--output=$stage/assets/denial-rk3562-packaging-source.zip" HEAD
if ($LASTEXITCODE -ne 0) { throw 'Could not package launcher source' }

$candidateEntries = @('deniald', 'denial-compositor-source.zip', 'denial-compositor-candidate.json')
foreach ($entry in $candidateEntries) {
    $old = Join-Path "$stage/assets" $entry
    if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Force }
}
if ($CompositorCandidate) {
    $sourceStatus = & git -C $CompositorSource status --porcelain
    if ($LASTEXITCODE -ne 0 -or $sourceStatus) { throw 'Compositor source must be clean and committed' }
    $sourceSha = & git -C $CompositorSource rev-parse HEAD
    if ($LASTEXITCODE -ne 0) { throw 'Cannot identify compositor source' }
    Copy-Item -LiteralPath $CompositorCandidate -Destination "$stage/assets/deniald" -Force
    & git -C $CompositorSource archive --format=zip "--output=$stage/assets/denial-compositor-source.zip" HEAD
    if ($LASTEXITCODE -ne 0) { throw 'Could not package compositor source' }
    $candidate = [ordered]@{
        kind = 'RK3562 experimental compositor and shell'
        sourceCommit = $sourceSha.Trim()
        binarySha256 = (Get-FileHash -LiteralPath "$stage/assets/deniald" -Algorithm SHA256).Hash.ToLowerInvariant()
        sourceSha256 = (Get-FileHash -LiteralPath "$stage/assets/denial-compositor-source.zip" -Algorithm SHA256).Hash.ToLowerInvariant()
        shellSha256 = (Get-FileHash -LiteralPath "$stage/assets/denial-shell-aot.so" -Algorithm SHA256).Hash.ToLowerInvariant()
        keyboardBlackScreen = 'Pending diagnosis on the affected device'
    }
    [IO.File]::WriteAllText("$stage/assets/denial-compositor-candidate.json", ($candidate | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
    [IO.File]::AppendAllText("$stage/assets/sources.html", '<p>RK3562 experimental compositor candidate <a href="denial-compositor-source.zip">Complete modified source</a> <a href="denial-compositor-candidate.json">Commit and checksums</a></p>', [Text.UTF8Encoding]::new($false))
}

Add-Type -AssemblyName System.Drawing
$icon = [Drawing.Image]::FromFile((Join-Path $root '../denial/assets/branding/denial-discord-icon.png'))
try {
    $thumbnail = [Drawing.Bitmap]::new($icon, 96, 96)
    try { $thumbnail.Save("$stage/icon.png", [Drawing.Imaging.ImageFormat]::Png) } finally { $thumbnail.Dispose() }
} finally { $icon.Dispose() }

$compiler = (LinuxPath $toolchain) + '/aarch64-buildroot-linux-gnu-gcc'
$library = "$stage/libs/libjsapi_denial_port.so"
$compileOptions = @('-std=gnu11','-O2','-Wall','-Wextra','-Werror','-Wno-unused-parameter',
    '-Wno-cast-function-type','-fPIC','-fvisibility=hidden','-shared','-s','-I',
    (LinuxPath "$Sdk/include"),(LinuxPath "$project/jsapi.c"),'-o',(LinuxPath $library))
& wsl.exe -d $Distro -- $compiler @compileOptions
if ($LASTEXITCODE -ne 0) { throw 'Denial native launcher build failed' }

& wsl.exe -d $Distro -- $compiler -std=gnu11 -O2 -Wall -Wextra -Werror (LinuxPath "$project/wpa-set-psk.c") -o (LinuxPath "$stage/assets/wpa-set-psk")
if ($LASTEXITCODE -ne 0) { throw 'Denial Wi-Fi control helper build failed' }

$waylandLibrary = LinuxPath "$dist/runtime/system/usr/lib/aarch64-linux-gnu/libwayland-client.so.0"
$eglCheck = LinuxPath "$stage/assets/settings-egl-check"
$waylandHeaders = LinuxPath "$root/build/wayland-headers"
& wsl.exe -d $Distro -- mkdir -p $waylandHeaders
if ($LASTEXITCODE -ne 0) { throw 'Could not prepare Wayland headers' }
& wsl.exe -d $Distro -- cp /usr/include/wayland-client.h /usr/include/wayland-client-core.h /usr/include/wayland-client-protocol.h /usr/include/wayland-util.h /usr/include/wayland-version.h $waylandHeaders
if ($LASTEXITCODE -ne 0) { throw 'Wayland development headers are required in the build distro' }
& wsl.exe -d $Distro -- $compiler -std=gnu11 -O2 -Wall -Wextra -Werror "-I$waylandHeaders" (LinuxPath "$project/settings-egl-check.c") $waylandLibrary '-Wl,--allow-shlib-undefined' -ldl -o $eglCheck
if ($LASTEXITCODE -ne 0) { throw 'Settings Wayland EGL probe build failed' }

$cxx = (LinuxPath $toolchain) + '/aarch64-buildroot-linux-gnu-g++'
$supervisor = LinuxPath "$stage/assets/display-session"
& wsl.exe -d $Distro -- $cxx -std=c++11 -O2 -Wall -Wextra -Werror -static-libstdc++ -static-libgcc (LinuxPath "$project/display-session.cpp") -o $supervisor
if ($LASTEXITCODE -ne 0) { throw 'Denial display supervisor build failed' }

$maliLink = LinuxPath (Join-Path (Split-Path $ToolchainRoot) 'device-package/payload/mali')
$eglShim = LinuxPath "$stage/assets/mali/libEGL.so.1"
& wsl.exe -d $Distro -- $compiler -O2 -Wall -Wextra -Werror -fPIC -shared '-Wl,-Bsymbolic-functions' '-Wl,-soname,libEGL.so.1' '-Wl,--no-as-needed' "-L$maliLink" (LinuxPath "$project/mali-egl.c") '-l:libmali_hook.so.1' '-l:libmali.so.1' -ldl -pthread -o $eglShim
if ($LASTEXITCODE -ne 0) { throw 'Mali EGL fence adapter build failed' }

Push-Location $stage
try {
    & $node "$cliRoot/src/cli.js" -c -q -p
    if ($LASTEXITCODE -ne 0) { throw 'Falcon AMR build failed' }
    $version = $package.version.Replace('.', '_')
    $artifact = "$($package.appid).$version.amr"
    & python "$PSScriptRoot/check-amr.py" $artifact "$project/package.json" $expectedHash
    if ($LASTEXITCODE -ne 0) { throw 'AMR content check failed' }
    Copy-Item -LiteralPath $artifact -Destination $dist -Force
    Get-FileHash -LiteralPath "$dist/$artifact" -Algorithm SHA256
} finally { Pop-Location }
