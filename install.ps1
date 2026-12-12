# Switchboard installer for Windows (works without Node.js), in Windows PowerShell 5.1 or PowerShell 7:
#
#   irm https://switchboard-agents.github.io/install.ps1 | iex
#
# Installs Node.js 24 privately if needed, installs the `switchboard-remote` npm package, then runs `sb setup`.
# Needs no administrator rights and changes no execution policy. SWITCHBOARD_HOME moves its data
# (default %USERPROFILE%\.switchboard). SWITCHBOARD_PACKAGE installs a local .tgz instead;
# SWITCHBOARD_SKIP_SETUP=1 stops before `sb setup`.
#
# Everything runs inside Install-Switchboard, which is called on the very last line: a download that is cut
# off part-way fails to parse and runs nothing. Failures throw (never `exit`, which would close the
# window of someone running this through iex).

function Install-Switchboard {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'   # the progress bar makes Invoke-WebRequest very slow in 5.1
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

    $sbHome = if ($env:SWITCHBOARD_HOME) { $env:SWITCHBOARD_HOME } else { Join-Path $env:USERPROFILE '.switchboard' }
    $localNode = Join-Path $sbHome 'node'
    $prefix = Join-Path $sbHome 'npm'
    $package = if ($env:SWITCHBOARD_PACKAGE) { $env:SWITCHBOARD_PACKAGE } else { 'switchboard-remote' }

    function Say([string]$text) { Write-Host ''; Write-Host $text -ForegroundColor Cyan }
    function Fail([string]$text) { throw "Switchboard install failed: $text" }

    function Test-NodeOk {
        $cmd = Get-Command node.exe -ErrorAction SilentlyContinue
        if (-not $cmd) { return $false }
        try { return ([int]((& $cmd.Source -v).Trim().TrimStart('v').Split('.')[0])) -ge 24 } catch { return $false }
    }

    # Tells running programs (Explorer, new terminals) that the environment changed.
    function Send-SettingChange {
        try {
            Add-Type -Namespace SbWin32 -Name Native -MemberDefinition '[DllImport("user32.dll", CharSet = CharSet.Auto, SetLastError = true)] public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint flags, uint timeout, out UIntPtr result);'
            $r = [UIntPtr]::Zero
            [void][SbWin32.Native]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$r)   # WM_SETTINGCHANGE
        } catch { }
    }

    # Adds a folder to the user's PATH (registry, no admin) and to this session; no duplicates. The registry
    # value keeps its type (REG_EXPAND_SZ) and its %VARIABLES%: it is read unexpanded and written as ExpandString.
    function Add-ToPath([string]$dir) {
        $raw = [string](Get-Item 'HKCU:\Environment').GetValue('Path', '', 'DoNotExpandEnvironmentNames')
        $parts = @($raw -split ';' | Where-Object { $_ })
        $want = $dir.TrimEnd('\')
        $known = $parts | Where-Object { $_.TrimEnd('\') -ieq $want -or [Environment]::ExpandEnvironmentVariables($_).TrimEnd('\') -ieq $want }
        if (-not $known) {
            $entry = if ($dir.StartsWith($env:USERPROFILE + '\', [StringComparison]::OrdinalIgnoreCase)) { '%USERPROFILE%' + $dir.Substring($env:USERPROFILE.Length) } else { $dir }
            Set-ItemProperty -Path 'HKCU:\Environment' -Name Path -Value ((@($entry) + $parts) -join ';') -Type ExpandString
            Send-SettingChange   # WM_SETTINGCHANGE
        }
        $session = @($env:Path -split ';' | Where-Object { $_ })
        if (-not ($session | Where-Object { $_.TrimEnd('\') -ieq $want })) { $env:Path = "$dir;$env:Path" }
    }

    function Install-Node {
        if ([Environment]::Is64BitOperatingSystem -eq $false) { Fail 'Switchboard needs 64-bit Windows.' }
        if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { $arch = 'arm64' } else { $arch = 'x64' }
        $base = 'https://nodejs.org/dist/latest-v24.x'
        try { $sums = (Invoke-WebRequest -UseBasicParsing "$base/SHASUMS256.txt").Content } catch { Fail "couldn't reach nodejs.org ($($_.Exception.Message))" }
        $pattern = '^([0-9a-fA-F]{64})\s+(node-v24\.[0-9.]+-win-' + $arch + '\.zip)\s*$'
        $found = $sums -split "`n" | ForEach-Object { [regex]::Match($_.Trim(), $pattern) } | Where-Object { $_.Success } | Select-Object -First 1
        if (-not $found) { Fail "couldn't find Node.js 24 for win-$arch at $base" }
        $sum = $found.Groups[1].Value
        $file = $found.Groups[2].Value
        Say "Installing Node.js ($file) into $localNode..."
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ("sb-node-" + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp | Out-Null
        try {
            $zip = Join-Path $tmp $file
            try { Invoke-WebRequest -UseBasicParsing "$base/$file" -OutFile $zip } catch { Fail "couldn't download Node.js ($($_.Exception.Message))" }
            if ((Get-FileHash -Algorithm SHA256 $zip).Hash -ne $sum.ToUpperInvariant()) { Fail 'the Node.js download failed its checksum' }
            Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $tmp 'x') -Force
            $inner = Get-ChildItem (Join-Path $tmp 'x') | Select-Object -First 1
            New-Item -ItemType Directory -Path $sbHome -Force | Out-Null
            # Unpack beside the old Node and swap, so a running bridge holding node.exe can't leave a half-deleted Node.
            $staging = "$localNode.new"
            $old = "$localNode.old"
            foreach ($d in @($staging, $old)) { if (Test-Path $d) { Remove-Item -Recurse -Force $d -ErrorAction SilentlyContinue } }
            Move-Item -LiteralPath $inner.FullName -Destination $staging
            if (Test-Path $localNode) {
                $sbCmd = Join-Path $prefix 'sb.cmd'
                if (Test-Path $sbCmd) { try { & $sbCmd service stop *> $null } catch { } }   # ours: let go of node.exe first
                try { Move-Item -LiteralPath $localNode -Destination $old -ErrorAction Stop } catch {
                    Remove-Item -Recurse -Force $staging -ErrorAction SilentlyContinue
                    Fail "couldn't replace Node.js in $localNode because it is in use. Run: sb service stop, then install again."
                }
            }
            Move-Item -LiteralPath $staging -Destination $localNode
            if (Test-Path $old) { Remove-Item -Recurse -Force $old -ErrorAction SilentlyContinue }
        } finally {
            Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
        }
        Add-ToPath $localNode
    }

    New-Item -ItemType Directory -Path $sbHome -Force | Out-Null
    if (Test-Path (Join-Path $localNode 'node.exe')) { $env:Path = "$localNode;$env:Path" }
    if (-not (Test-NodeOk)) {
        Install-Node
        if (-not (Test-NodeOk)) { Fail "Node.js 24 didn't install correctly" }
    }
    if (Test-Path (Join-Path $localNode 'node.exe')) { Add-ToPath $localNode }

    Say 'Installing switchboard-remote...'
    New-Item -ItemType Directory -Path $prefix -Force | Out-Null
    # npm.cmd, not npm: the npm.ps1 next to it is blocked by the default execution policy.
    & npm.cmd install -g --prefix $prefix --no-audit --no-fund --loglevel=error $package
    if ($LASTEXITCODE -ne 0) { Fail "npm couldn't install $package" }
    Add-ToPath $prefix
    $sb = Join-Path $prefix 'sb.cmd'
    if (-not (Test-Path $sb)) { Fail "sb wasn't installed correctly" }

    Write-Host "Installed: $(& $sb --version)"
    if ($env:SWITCHBOARD_SKIP_SETUP -eq '1') { Write-Host 'Skipping sb setup (SWITCHBOARD_SKIP_SETUP=1).'; return }
    & $sb setup
    if ($LASTEXITCODE -ne 0) { Fail "sb setup didn't finish (code $LASTEXITCODE)" }
}

Install-Switchboard
