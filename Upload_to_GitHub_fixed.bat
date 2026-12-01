@echo off
setlocal DisableDelayedExpansion
set "PAV7_GITHUB_BAT=%~f0"
powershell.exe -NoLogo -NoProfile -Command "$lines = @(Get-Content -LiteralPath $env:PAV7_GITHUB_BAT -Encoding UTF8 -ErrorAction Stop); $marker = [Array]::IndexOf($lines, ':PAV7_POWERSHELL'); if ($marker -lt 0) { exit 1 }; & ([ScriptBlock]::Create(($lines[($marker + 1)..($lines.Count - 1)] -join [Environment]::NewLine)))"
set "PAV7_GITHUB_EXIT=%ERRORLEVEL%"
echo(
pause
exit /b %PAV7_GITHUB_EXIT%

:PAV7_POWERSHELL
$ErrorActionPreference = 'Stop'
$placeholder = '/NICKNAME/REPOSITORY(?:\.git)?/?$'
$httpsRepository = '^https://github\.com/[a-z0-9-]+/[a-z0-9_.-]+/?$'
$sshRepository = '^(?:git@github\.com:|ssh://git@github\.com/)[a-z0-9-]+/[a-z0-9_.-]+/?$'

function Invoke-Git {
    & $git @args
    if ($LASTEXITCODE -ne 0) {
        throw "Git $($args[0]) failed (exit code $LASTEXITCODE). See the Git message above."
    }
}

function Read-RepositoryUrl {
    $url = (Read-Host 'Paste the HTTPS URL of your GitHub repository').Trim().TrimEnd('/')
    if ($url -notmatch $httpsRepository -or $url -match $placeholder) {
        throw 'Enter the actual repository URL, for example https://github.com/your-account/your-project.git.'
    }
    return $url
}

function Set-CommitIdentity {
    if (-not (& $git config --get user.name)) {
        $name = (Read-Host 'Name to show on the commit').Trim()
        if (-not $name) { throw 'Commit author name is required.' }
        Invoke-Git config --local -- user.name $name
    }
    if (-not (& $git config --get user.email)) {
        $email = (Read-Host 'Email for the commit (GitHub noreply email is accepted)').Trim()
        if ($email -notmatch '^[^\s<>@]+@[^\s<>@]+$') { throw 'Enter a valid commit email.' }
        Invoke-Git config --local -- user.email $email
    }
}

try {
    $gitCommand = Get-Command git.exe -CommandType Application -ErrorAction SilentlyContinue
    if (-not $gitCommand) { throw 'Git for Windows was not found on PATH.' }
    $git = $gitCommand.Source
    $folder = [IO.Path]::GetDirectoryName($env:PAV7_GITHUB_BAT)
    Set-Location -LiteralPath $folder

    if (-not (Test-Path -LiteralPath '.git')) {
        $parent = [IO.Directory]::GetParent($folder)
        while ($parent) {
            if (Test-Path -LiteralPath (Join-Path $parent.FullName '.git')) {
                throw "This folder is inside an existing Git repository. Put this BAT in its root: $($parent.FullName)"
            }
            $parent = $parent.Parent
        }
        $url = Read-RepositoryUrl
        Invoke-Git init -b main
        Invoke-Git remote add origin $url
    } elseif (@(Invoke-Git remote) -notcontains 'origin') {
        $url = Read-RepositoryUrl
        Invoke-Git remote add origin $url
    }

    $pushUrls = @(Invoke-Git remote get-url --push --all origin)
    if ($pushUrls.Count -ne 1) {
        throw 'Origin has multiple push URLs. Configure a single destination for this upload.'
    }
    if ($pushUrls[0] -match $placeholder) {
        $url = Read-RepositoryUrl
        if ((Invoke-Git remote get-url origin) -match $placeholder) {
            Invoke-Git remote set-url origin $url
        }
        if ((Invoke-Git remote get-url --push origin) -match $placeholder) {
            Invoke-Git remote set-url --push origin $url
        }
        $pushUrls = @(Invoke-Git remote get-url --push --all origin)
    }
    $pushUrl = $pushUrls[0]
    if ($pushUrl -notmatch $httpsRepository -and $pushUrl -notmatch $sshRepository) {
        throw 'The current origin does not point to a standard github.com repository URL. Check git remote -v.'
    }

    $branch = & $git symbolic-ref --quiet --short HEAD
    if ($LASTEXITCODE -ne 0 -or -not $branch) {
        throw 'No branch is checked out. Switch to a local branch and rerun this BAT.'
    }

    Write-Host "Folder: $folder"
    Write-Host "Destination: $pushUrl ($branch)"
    Invoke-Git add -A
    & $git diff --cached --quiet --
    switch ($LASTEXITCODE) {
        0 { Write-Host 'No new changes to commit.' }
        1 {
            Set-CommitIdentity
            Invoke-Git commit -m 'Update files'
        }
        default { throw 'Git could not check the staged changes.' }
    }

    & $git rev-parse --verify --quiet HEAD | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'No commit exists yet. Add files and run again.' }

    Invoke-Git push --set-upstream origin "HEAD:refs/heads/$branch"
    Write-Host 'Upload complete.'
    exit 0
} catch {
    Write-Host ("Upload stopped: " + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
