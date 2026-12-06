# Plip for Windows, installed (or updated) from PowerShell:
#
#   irm https://raw.githubusercontent.com/hussainn7/plip-oss/main/install.ps1 | iex
#
# It finds the newest Plip for Windows on GitHub (hussainn7/plip-oss: a release if there is one, else the newest
# beta), downloads the installer and its .sha256, refuses it if they don't match, and runs it: Plip installs for this
# Windows account with no administrator prompt (README, "Windows"). Run it again to update. A browser's download of an
# installer that isn't signed yet gets SmartScreen's "Windows protected your PC" first; one PowerShell downloads
# doesn't, and Microsoft Defender scans it the same either way.
#
# For a test: PLIP_INSTALL_RELEASES (a file of GitHub's releases JSON, read instead of the API) and
# PLIP_INSTALL_DRYRUN=1 (say what it would install, download nothing).

& {                                               # its own scope: nothing it sets stays in their session
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'          # Windows PowerShell's progress bar makes downloads many times slower
    $repo = 'hussainn7/plip-oss'

    function Write-Plip([string]$text) { Write-Host "Plip: $text" }

    if (-not [Environment]::Is64BitOperatingSystem) {
        Write-Plip 'needs 64-bit Windows 10 or 11.'
        return
    }
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }

    $headers = @{ 'User-Agent' = 'plip-install'; 'Accept' = 'application/vnd.github+json' }
    if ($env:PLIP_INSTALL_RELEASES) {
        $releases = Get-Content -Raw $env:PLIP_INSTALL_RELEASES | ConvertFrom-Json
    } else {
        $releases = Invoke-RestMethod "https://api.github.com/repos/$repo/releases?per_page=30" -Headers $headers
    }

    # a release for everyone first; until there is one with a Windows installer, the newest beta
    $windows = @($releases | Where-Object { -not $_.draft -and @($_.assets | Where-Object { $_.name -like 'Plip-Setup-*.exe' }).Count })
    $release = @($windows | Where-Object { -not $_.prerelease })[0]
    if (-not $release) { $release = $windows[0] }
    if (-not $release) {
        Write-Plip "there's no Windows build on GitHub yet ($repo)."
        return
    }
    $exe = @($release.assets | Where-Object { $_.name -like 'Plip-Setup-*.exe' })[0]
    $sum = @($release.assets | Where-Object { $_.name -eq "$($exe.name).sha256" })[0]
    if (-not $sum) {
        Write-Plip "$($release.tag_name) has no checksum for $($exe.name), so it isn't installed."
        return
    }
    $kind = if ($release.prerelease) { 'beta ' } else { '' }
    Write-Plip "installing $kind$($release.tag_name) ($([math]::Round($exe.size / 1MB)) MB)"
    if ($env:PLIP_INSTALL_DRYRUN) { Write-Plip "would download $($exe.browser_download_url)"; return }

    $folder = Join-Path $env:TEMP ('plip-install-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $folder | Out-Null
    try {
        $setup = Join-Path $folder $exe.name
        Invoke-WebRequest $exe.browser_download_url -OutFile $setup -Headers @{ 'User-Agent' = 'plip-install' } -UseBasicParsing
        # to a file and read back: Windows PowerShell gives a .sha256's content as bytes, PowerShell 7 as text
        $sumFile = Join-Path $folder 'checksum.sha256'
        Invoke-WebRequest $sum.browser_download_url -OutFile $sumFile -Headers @{ 'User-Agent' = 'plip-install' } -UseBasicParsing
        $expected = (Get-Content -Raw $sumFile).Trim().Split()[0]
        $actual = (Get-FileHash -Algorithm SHA256 $setup).Hash
        if ($actual -ne $expected) {
            Write-Plip "the download doesn't match its checksum, so it isn't installed. Try again in a minute."
            return
        }
        # from an administrator's PowerShell Plip would start as administrator: install, and let them start it from Start
        $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
        # waits for the installer alone: Start-Process -Wait also waits for what it starts, and it starts Plip, so the
        # line never came back while Plip ran (found installing 0.14.0 over 0.13.2)
        $start = @{ FilePath = $setup; PassThru = $true }
        if ($admin) { $start.ArgumentList = '/NOLAUNCH' }     # (Windows PowerShell refuses an empty -ArgumentList)
        try {
            $run = Start-Process @start
            $null = $run.Handle                              # (Windows PowerShell keeps no exit code without it)
            $run.WaitForExit()
        } catch {
            # Microsoft Defender's stricter rules (attack surface reduction, Smart App Control) can stop a new program
            # that isn't signed yet from starting at all: say where to get it instead of a red error
            Write-Plip "Windows didn't let the installer start ($($_.Exception.Message.Trim()))."
            Write-Plip "download it from $($release.html_url) instead, and open it from your Downloads."
            return
        }
        if ($run.ExitCode -ne 0) { Write-Plip "the installer stopped (exit code $($run.ExitCode))."; return }
        if ($admin) { Write-Plip 'installed. Start Plip from the Start menu (it was left closed: this PowerShell is an administrator''s).' }
        else { Write-Plip 'installed. Hold Ctrl+Win and ask.' }
    } finally {
        Remove-Item -Recurse -Force $folder -ErrorAction SilentlyContinue
    }
}
