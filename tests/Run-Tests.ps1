[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $repoRoot 'CloudCartridge.Core.psm1') -Force
Import-Module (Join-Path $repoRoot 'CloudCartridge.SaveGuardian.psm1') -Force
Import-Module (Join-Path $repoRoot 'CloudCartridge.Playlists.psm1') -Force
Import-Module (Join-Path $repoRoot 'CloudCartridge.Host.psm1') -Force
Import-Module (Join-Path $repoRoot 'CloudCartridge.HostApi.psm1') -Force
Import-Module (Join-Path $repoRoot 'CloudCartridge.Mister.psm1') -Force
$script:passed = 0
$script:failed = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Invoke-Test {
    param([string]$Name, [scriptblock]$Body)
    try {
        & $Body
        $script:passed++
        Write-Host "PASS $Name" -ForegroundColor Green
    } catch {
        $script:failed++
        Write-Host "FAIL $Name :: $($_.Exception.Message)" -ForegroundColor Red
        if ($_.ScriptStackTrace) {
            Write-Host "  $($_.ScriptStackTrace)" -ForegroundColor DarkRed
        }
    }
}

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('cloudcartridge-tests-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

try {
    Invoke-Test 'PowerShell scripts parse as UTF-8' {
        $scripts = Get-ChildItem -LiteralPath $repoRoot -Recurse -File | Where-Object { $_.Extension -in @('.ps1', '.psm1') }
        foreach ($scriptFile in $scripts) {
            $text = [System.IO.File]::ReadAllText($scriptFile.FullName, [System.Text.Encoding]::UTF8)
            $tokens = $null
            $errors = $null
            [System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$errors) | Out-Null
            Assert-True ($errors.Count -eq 0) "Erro de sintaxe em $($scriptFile.Name)"
        }
    }

    Invoke-Test 'Tracked JSON files are valid' {
        Get-ChildItem -LiteralPath $repoRoot -File -Filter '*.json' | ForEach-Object {
            Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json | Out-Null
        }
    }

    Invoke-Test 'Standalone-only systems are not unresolved RetroArch cores' {
        $coreMappings = Get-Content -LiteralPath (Join-Path $repoRoot 'core_mapping.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $standaloneMappings = Get-Content -LiteralPath (Join-Path $repoRoot 'standalone_emulators.template.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert-True ($null -eq $coreMappings.'Nintendo - Wii U') 'Wii U ainda aparece como core RetroArch nao configurado.'
        Assert-True ($null -ne $standaloneMappings.'Nintendo - Wii U') 'Wii U perdeu o mapeamento standalone do Cemu.'
    }

    Invoke-Test 'Default config is stable' {
        $config = Get-CloudCartridgeConfig -ConfigPath (Join-Path $tempRoot 'missing.json')
        Assert-True ($config.retention_days -eq 3) 'Retencao padrao incorreta.'
        Assert-True ($config.max_concurrent_downloads -eq 3) 'Concorrencia padrao incorreta.'
    }

    Invoke-Test 'Invalid config is rejected' {
        $configPath = Join-Path $tempRoot 'invalid.json'
        [System.IO.File]::WriteAllText($configPath, '{"retention_days":0}', [System.Text.Encoding]::UTF8)
        $rejected = $false
        try { Get-CloudCartridgeConfig -ConfigPath $configPath | Out-Null } catch { $rejected = $true }
        Assert-True $rejected 'Configuracao invalida foi aceita.'
    }

    Invoke-Test 'Cache policy supports preview, apply and off' {
        $policyPath = Join-Path $tempRoot 'policy\config.json'
        $preview = Update-CloudCartridgeConfig -ConfigPath $policyPath -Values @{ retention_days = 14; cleanup_enabled = $true } -DryRun
        Assert-True ($preview.retention_days -eq 14 -and $preview.cleanup_enabled) 'Preview de 14 dias incorreto.'
        Assert-True (-not (Test-Path -LiteralPath $policyPath)) 'Dry-run gravou config.json.'

        $disabled = Update-CloudCartridgeConfig -ConfigPath $policyPath -Values @{ retention_days = $null; cleanup_enabled = $false }
        Assert-True ($null -eq $disabled.retention_days -and -not $disabled.cleanup_enabled) 'Politica off incorreta.'
        Assert-True (Test-Path -LiteralPath $policyPath -PathType Leaf) 'Aplicacao nao criou config.json.'

        $enabled = Update-CloudCartridgeConfig -ConfigPath $policyPath -Values @{ retention_days = 7; cleanup_enabled = $true }
        Assert-True ($enabled.retention_days -eq 7 -and $enabled.cleanup_enabled) 'Reativacao em 7 dias incorreta.'
    }

    Invoke-Test 'Managed path guard rejects traversal and prefix collision' {
        $root = Join-Path $tempRoot 'cache'
        Assert-True (Test-CloudCartridgePathWithinRoot -Path (Join-Path $root 'Console\Game.chd') -Root $root) 'Caminho interno rejeitado.'
        Assert-True (-not (Test-CloudCartridgePathWithinRoot -Path (Join-Path $tempRoot 'cache-evil\Game.chd') -Root $root)) 'Colisao de prefixo aceita.'
        Assert-True (-not (Test-CloudCartridgePathWithinRoot -Path (Join-Path $root '..\outside.chd') -Root $root)) 'Traversal aceito.'
    }

    Invoke-Test 'Portable emulator detection refreshes without installing' {
        $portablePath = Join-Path $tempRoot 'portable\retroarch.exe'
        $missing = Find-CloudCartridgeExecutable -CandidatePaths @($portablePath)
        Assert-True ($missing.state -eq 'not_installed' -and $null -eq $missing.path) 'Ausencia foi detectada incorretamente.'
        Assert-True (-not (Test-Path -LiteralPath $portablePath)) 'Detector instalou ou criou executavel.'

        New-Item -ItemType Directory -Path ([System.IO.Path]::GetDirectoryName($portablePath)) -Force | Out-Null
        [System.IO.File]::WriteAllBytes($portablePath, [byte[]](77, 90, 0, 0))
        $detected = Find-CloudCartridgeExecutable -CandidatePaths @($portablePath)
        Assert-True ($detected.state -eq 'detected' -and $detected.path -eq [System.IO.Path]::GetFullPath($portablePath)) 'Executavel portatil nao foi detectado apos refresh.'
    }

    Invoke-Test 'Atomic JSON write leaves no partial residue' {
        $jsonPath = Join-Path $tempRoot 'state\registry.json'
        Write-CloudCartridgeJsonAtomic -InputObject ([PSCustomObject]@{ ok = $true; count = 2 }) -Path $jsonPath
        $loaded = Get-Content -LiteralPath $jsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert-True ($loaded.ok -eq $true -and $loaded.count -eq 2) 'JSON atomico invalido.'
        $jsonDirectory = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($jsonPath))
        Assert-True (@(Get-ChildItem -LiteralPath $jsonDirectory -Filter '*.partial.*').Count -eq 0) 'Residuo partial encontrado.'
    }

    Invoke-Test 'Cache pin previews and applies only inside managed root' {
        $cacheRoot = Join-Path $tempRoot 'pin-cache'
        $gamePath = Join-Path $cacheRoot 'Console\Game.chd'
        $registryPath = Join-Path $cacheRoot '.cache_registry.json'
        $games = [PSCustomObject]@{}
        $games | Add-Member -MemberType NoteProperty -Name $gamePath -Value ([PSCustomObject]@{ catalog_id = 'game-001'; is_pinned = $false; status = 'local_cached' })
        Write-CloudCartridgeJsonAtomic -InputObject ([PSCustomObject]@{ retention_days = 3; games = $games }) -Path $registryPath

        $preview = Set-CloudCartridgeCachePin -RegistryPath $registryPath -ManagedRoot $cacheRoot -Identifier 'game-001' -Pinned $true -DryRun
        Assert-True (-not $preview.applied -and $preview.pinned) 'Preview de pin incorreto.'
        $afterPreview = Get-Content -LiteralPath $registryPath -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert-True (-not [bool]$afterPreview.games.$gamePath.is_pinned) 'Preview alterou o registro.'

        $applied = Set-CloudCartridgeCachePin -RegistryPath $registryPath -ManagedRoot $cacheRoot -Identifier $gamePath -Pinned $true
        Assert-True ($applied.applied) 'Pin nao foi aplicado.'
        $afterApply = Get-Content -LiteralPath $registryPath -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert-True ([bool]$afterApply.games.$gamePath.is_pinned) 'Registro nao persistiu pin.'

        $outsideGames = [PSCustomObject]@{}
        $outsidePath = Join-Path $tempRoot 'outside\Game.chd'
        $outsideGames | Add-Member -MemberType NoteProperty -Name $outsidePath -Value ([PSCustomObject]@{ catalog_id = 'outside-001'; is_pinned = $false })
        Write-CloudCartridgeJsonAtomic -InputObject ([PSCustomObject]@{ games = $outsideGames }) -Path $registryPath
        $rejected = $false
        try { Set-CloudCartridgeCachePin -RegistryPath $registryPath -ManagedRoot $cacheRoot -Identifier 'outside-001' -Pinned $true | Out-Null } catch { $rejected = $true }
        Assert-True $rejected 'Pin fora da raiz gerenciada foi aceito.'
    }

    Invoke-Test 'Cache cleanup preserves recent, pinned and unsafe entries' {
        $cleanupRoot = Join-Path $tempRoot 'cleanup-cache'
        $cleanupRegistry = Join-Path $cleanupRoot '.cache_registry.json'
        $now = [DateTime]::UtcNow
        $recentPath = Join-Path $cleanupRoot 'Console\Recent.chd'
        $expiredPath = Join-Path $cleanupRoot 'Console\Expired.chd'
        $pinnedPath = Join-Path $cleanupRoot 'Console\Pinned.chd'
        $protectedPath = Join-Path $cleanupRoot '_RA_SAVES\Save.srm'
        $outsidePath = Join-Path $tempRoot 'outside-cache\Outside.chd'
        foreach ($path in @($recentPath, $expiredPath, $pinnedPath, $protectedPath, $outsidePath)) {
            New-Item -ItemType Directory -Path ([System.IO.Path]::GetDirectoryName($path)) -Force | Out-Null
            [System.IO.File]::WriteAllBytes($path, [byte[]](1, 2, 3))
        }
        $games = [PSCustomObject]@{}
        $games | Add-Member NoteProperty $recentPath ([PSCustomObject]@{ title = 'Recent'; last_played = $now.AddDays(-1).ToString('o'); status = 'local_cached'; is_pinned = $false })
        $games | Add-Member NoteProperty $expiredPath ([PSCustomObject]@{ title = 'Expired'; last_played = $now.AddDays(-5).ToString('o'); status = 'local_cached'; is_pinned = $false })
        $games | Add-Member NoteProperty $pinnedPath ([PSCustomObject]@{ title = 'Pinned'; last_played = $now.AddDays(-20).ToString('o'); status = 'local_cached'; is_pinned = $true })
        $games | Add-Member NoteProperty $protectedPath ([PSCustomObject]@{ title = 'Save'; last_played = $now.AddDays(-20).ToString('o'); status = 'local_cached'; is_pinned = $false })
        $games | Add-Member NoteProperty $outsidePath ([PSCustomObject]@{ title = 'Outside'; last_played = $now.AddDays(-20).ToString('o'); status = 'local_cached'; is_pinned = $false })
        Write-CloudCartridgeJsonAtomic -InputObject ([PSCustomObject]@{ games = $games }) -Path $cleanupRegistry

        $preview = @(Invoke-CloudCartridgeCacheCleanup -RegistryPath $cleanupRegistry -ManagedRoot $cleanupRoot -RetentionDays 3 -CleanupEnabled $true -DryRun)
        Assert-True (($preview | Where-Object path -eq $expiredPath).decision -eq 'dehydrate') 'Expirado nao entrou no plano.'
        Assert-True (($preview | Where-Object path -eq $recentPath).reason -eq 'not_expired') 'Recente seria removido.'
        Assert-True (($preview | Where-Object path -eq $pinnedPath).reason -eq 'pinned') 'Fixado seria removido.'
        Assert-True (($preview | Where-Object path -eq $protectedPath).reason -eq 'outside_managed_cache') 'Save protegido seria removido.'
        Assert-True (($preview | Where-Object path -eq $outsidePath).reason -eq 'outside_managed_cache') 'Arquivo externo seria removido.'

        $applied = @(Invoke-CloudCartridgeCacheCleanup -RegistryPath $cleanupRegistry -ManagedRoot $cleanupRoot -RetentionDays 3 -CleanupEnabled $true -DehydrateAction { param($path) return $path -eq $expiredPath })
        Assert-True (($applied | Where-Object path -eq $expiredPath).decision -eq 'dehydrated') 'Expirado nao foi desidratado.'
        $after = Get-Content -LiteralPath $cleanupRegistry -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert-True ($after.games.$expiredPath.status -eq 'cloud_only') 'Registro nao confirmou desidratacao.'
        Assert-True ($after.games.$recentPath.status -eq 'local_cached') 'Recente mudou de estado.'

        $after.games.$expiredPath.status = 'local_cached'
        Write-CloudCartridgeJsonAtomic -InputObject $after -Path $cleanupRegistry
        $failed = @(Invoke-CloudCartridgeCacheCleanup -RegistryPath $cleanupRegistry -ManagedRoot $cleanupRoot -RetentionDays 3 -CleanupEnabled $true -DehydrateAction { return $false })
        Assert-True (($failed | Where-Object path -eq $expiredPath).decision -eq 'failed') 'Falha de desidratacao nao foi reportada.'
        $afterFailure = Get-Content -LiteralPath $cleanupRegistry -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert-True ($afterFailure.games.$expiredPath.status -eq 'local_cached') 'Falha marcou cache como removido.'

        Assert-True (-not (Test-CloudCartridgeDehydratedState -Path $expiredPath)) 'Arquivo NTFS comum foi confundido com placeholder desidratado.'
        $unconfirmed = @(Invoke-CloudCartridgeCacheCleanup -RegistryPath $cleanupRegistry -ManagedRoot $cleanupRoot -RetentionDays 3 -CleanupEnabled $true)
        Assert-True (($unconfirmed | Where-Object path -eq $expiredPath).decision -eq 'failed') 'Comando sem desidratacao real foi aceito.'
        $afterUnconfirmed = Get-Content -LiteralPath $cleanupRegistry -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert-True ($afterUnconfirmed.games.$expiredPath.status -eq 'local_cached') 'Desidratacao nao confirmada alterou o registro.'
    }

    Invoke-Test 'CLI cache cleanup previews without changing registry' {
        $cliRoot = Join-Path $tempRoot 'cleanup-cli'
        $cliLibrary = Join-Path $cliRoot 'library'
        $cliGame = Join-Path $cliLibrary 'Console\Expired.chd'
        $cliRegistry = Join-Path $cliLibrary '.cache_registry.json'
        New-Item -ItemType Directory -Path ([System.IO.Path]::GetDirectoryName($cliGame)) -Force | Out-Null
        [System.IO.File]::WriteAllBytes($cliGame, [byte[]](1, 2, 3))
        Copy-Item -LiteralPath (Join-Path $repoRoot 'CloudCartridge.Core.psm1') -Destination $cliRoot
        Copy-Item -LiteralPath (Join-Path $repoRoot 'CloudCartridge.SaveGuardian.psm1') -Destination $cliRoot
        Copy-Item -LiteralPath (Join-Path $repoRoot 'CloudCartridge.Playlists.psm1') -Destination $cliRoot
        Copy-Item -LiteralPath (Join-Path $repoRoot 'CloudCartridge.Host.psm1') -Destination $cliRoot
        Copy-Item -LiteralPath (Join-Path $repoRoot 'CloudCartridge.Mister.psm1') -Destination $cliRoot
        Copy-Item -LiteralPath (Join-Path $repoRoot 'mister_compatibility.template.json') -Destination $cliRoot
        Copy-Item -LiteralPath (Join-Path $repoRoot 'CloudCartridge.ps1') -Destination $cliRoot
        Write-CloudCartridgeJsonAtomic -InputObject ([PSCustomObject]@{
            local_roms_path = $cliLibrary
            retention_days = 3
            cleanup_enabled = $true
        }) -Path (Join-Path $cliRoot 'config.json')
        $games = [PSCustomObject]@{}
        $games | Add-Member NoteProperty $cliGame ([PSCustomObject]@{
            title = 'Expired'
            last_played = ([DateTime]::UtcNow.AddDays(-5).ToString('o'))
            status = 'local_cached'
            is_pinned = $false
        })
        Write-CloudCartridgeJsonAtomic -InputObject ([PSCustomObject]@{ games = $games }) -Path $cliRegistry

        $output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $cliRoot 'CloudCartridge.ps1') cache cleanup --json 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "CLI cleanup falhou: $($output -join ' ')"
        $result = ($output -join "`n") | ConvertFrom-Json
        Assert-True ($result.dry_run -and -not $result.applied -and $result.candidates -eq 1) 'CLI nao apresentou a limpeza esperada.'
        $afterPreview = Get-Content -LiteralPath $cliRegistry -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert-True ($afterPreview.games.$cliGame.status -eq 'local_cached') 'CLI em preview alterou o registro.'
    }

    Invoke-Test 'Download journal deduplicates and orders priorities' {
        $downloadRoot = Join-Path $tempRoot 'download-cache'
        $journalPath = Join-Path $downloadRoot '.download_jobs.json'
        $gameA = Join-Path $downloadRoot 'Console\Game A.chd'
        $gameB = Join-Path $downloadRoot 'Console\Game B.chd'
        $gameC = Join-Path $downloadRoot 'Console\Game C.chd'

        $first = Register-CloudCartridgeDownloadJob -JournalPath $journalPath -ManagedRoot $downloadRoot -FilePath $gameA -CatalogId 'game-a' -Priority prefetch
        $duplicate = Register-CloudCartridgeDownloadJob -JournalPath $journalPath -ManagedRoot $downloadRoot -FilePath $gameA -CatalogId 'game-a' -Priority current
        Assert-True (-not $first.deduplicated -and $duplicate.deduplicated) 'Job duplicado nao foi deduplicado.'
        Assert-True ($first.job.job_id -eq $duplicate.job.job_id) 'Deduplicacao criou outro job.'

        $null = Register-CloudCartridgeDownloadJob -JournalPath $journalPath -ManagedRoot $downloadRoot -FilePath $gameB -CatalogId 'game-b' -Priority current
        $null = Register-CloudCartridgeDownloadJob -JournalPath $journalPath -ManagedRoot $downloadRoot -FilePath $gameC -CatalogId 'game-c' -Priority resume
        $jobs = @(Get-CloudCartridgeDownloadJobs -JournalPath $journalPath)
        Assert-True ($jobs.Count -eq 3) 'Quantidade de jobs incorreta.'
        Assert-True ($jobs[0].catalog_id -eq 'game-b' -and $jobs[1].catalog_id -eq 'game-c' -and $jobs[2].catalog_id -eq 'game-a') 'Prioridades em ordem incorreta.'

        $testHash = ('a' * 64)
        $completed = Set-CloudCartridgeDownloadJobState -JournalPath $journalPath -JobId $first.job.job_id -State completed -BytesDownloaded 10 -TotalBytes 10 -ContentSha256 $testHash
        Assert-True ($completed.state -eq 'completed' -and $completed.bytes_downloaded -eq 10) 'Estado do job nao persistiu.'
        Assert-True ($completed.content_sha256 -eq $testHash) 'Checksum do job nao persistiu.'
        $replacement = Register-CloudCartridgeDownloadJob -JournalPath $journalPath -ManagedRoot $downloadRoot -FilePath $gameA -CatalogId 'game-a' -Priority current
        Assert-True (-not $replacement.deduplicated -and $replacement.job.job_id -ne $first.job.job_id) 'Job concluido bloqueou nova solicitacao.'

        $schedulePath = Join-Path $downloadRoot '.schedule_jobs.json'
        $low = Register-CloudCartridgeDownloadJob -JournalPath $schedulePath -ManagedRoot $downloadRoot -FilePath $gameA -CatalogId 'low' -Priority prefetch
        $high = Register-CloudCartridgeDownloadJob -JournalPath $schedulePath -ManagedRoot $downloadRoot -FilePath $gameB -CatalogId 'high' -Priority current
        Assert-True (-not (Enter-CloudCartridgeDownloadJob -JournalPath $schedulePath -JobId $low.job.job_id -MaxConcurrent 1)) 'Prefetch furou a prioridade.'
        Assert-True (Enter-CloudCartridgeDownloadJob -JournalPath $schedulePath -JobId $high.job.job_id -MaxConcurrent 1) 'Job atual nao obteve slot.'
        $null = Set-CloudCartridgeDownloadJobState -JournalPath $schedulePath -JobId $high.job.job_id -State completed
        Assert-True (Enter-CloudCartridgeDownloadJob -JournalPath $schedulePath -JobId $low.job.job_id -MaxConcurrent 1) 'Prefetch nao obteve slot liberado.'
    }

    Invoke-Test 'Concurrent requests create only one download job' {
        $parallelRoot = Join-Path $tempRoot 'parallel-cache'
        $parallelJournal = Join-Path $parallelRoot '.download_jobs.json'
        $parallelGame = Join-Path $parallelRoot 'Console\Parallel Game.chd'
        $gatePath = Join-Path $parallelRoot 'start.gate'
        New-Item -ItemType Directory -Path $parallelRoot -Force | Out-Null
        $worker = {
            param($ModulePath, $JournalPath, $ManagedRoot, $FilePath, $GatePath)
            Import-Module $ModulePath -Force
            while (-not (Test-Path -LiteralPath $GatePath)) { Start-Sleep -Milliseconds 20 }
            Register-CloudCartridgeDownloadJob -JournalPath $JournalPath -ManagedRoot $ManagedRoot -FilePath $FilePath -CatalogId 'parallel-game' -Priority current
        }
        $jobOne = Start-Job -ScriptBlock $worker -ArgumentList (Join-Path $repoRoot 'CloudCartridge.Core.psm1'), $parallelJournal, $parallelRoot, $parallelGame, $gatePath
        $jobTwo = Start-Job -ScriptBlock $worker -ArgumentList (Join-Path $repoRoot 'CloudCartridge.Core.psm1'), $parallelJournal, $parallelRoot, $parallelGame, $gatePath
        try {
            [System.IO.File]::WriteAllText($gatePath, 'go', [System.Text.Encoding]::ASCII)
            $null = Wait-Job -Job @($jobOne, $jobTwo) -Timeout 15
            Assert-True ($jobOne.State -eq 'Completed' -and $jobTwo.State -eq 'Completed') 'Workers paralelos nao terminaram.'
            $results = @((Receive-Job $jobOne), (Receive-Job $jobTwo))
            Assert-True (@($results | Where-Object { $_.deduplicated }).Count -eq 1) 'Deduplicacao paralela nao elegeu um unico job.'
            Assert-True (@($results | Where-Object { -not $_.deduplicated }).Count -eq 1) 'Quantidade de criadores do job incorreta.'
            Assert-True (@(Get-CloudCartridgeDownloadJobs -JournalPath $parallelJournal).Count -eq 1) 'Journal paralelo contem jobs duplicados.'
        } finally {
            Remove-Job -Job @($jobOne, $jobTwo) -Force -ErrorAction SilentlyContinue
        }
    }

    Invoke-Test 'Save sync creates, deduplicates and versions conflicts' {
        $source = Join-Path $tempRoot 'source.srm'
        $destinationRoot = Join-Path $tempRoot 'remote-saves'
        $destination = Join-Path $destinationRoot 'retroarch\game.srm'
        [System.IO.File]::WriteAllText($source, 'save-v1', [System.Text.Encoding]::UTF8)
        $created = Copy-CloudCartridgeSaveSafely -SourcePath $source -DestinationPath $destination -DestinationRoot $destinationRoot
        Assert-True ($created.status -eq 'created') 'Primeira copia nao criada.'
        $unchanged = Copy-CloudCartridgeSaveSafely -SourcePath $source -DestinationPath $destination -DestinationRoot $destinationRoot
        Assert-True ($unchanged.status -eq 'unchanged') 'Save identico nao deduplicado.'
        [System.IO.File]::WriteAllText($source, 'save-v2', [System.Text.Encoding]::UTF8)
        $updated = Copy-CloudCartridgeSaveSafely -SourcePath $source -DestinationPath $destination -DestinationRoot $destinationRoot
        Assert-True ($updated.status -eq 'updated_with_backup') 'Conflito nao versionado.'
        Assert-True (Test-Path -LiteralPath $updated.backup_path -PathType Leaf) 'Backup do conflito ausente.'
        Assert-True ((Get-Content -LiteralPath $updated.backup_path -Raw) -eq 'save-v1') 'Backup anterior incorreto.'
        Assert-True ((Get-Content -LiteralPath $destination -Raw) -eq 'save-v2') 'Destino atualizado incorretamente.'
    }

    Invoke-Test 'Save Guardian uses three-way hashes instead of timestamps' {
        $guardianRoot = Join-Path $tempRoot 'guardian-decisions'
        $local = Join-Path $guardianRoot 'local\game.srm'
        $remote = Join-Path $guardianRoot 'remote\game.srm'
        New-Item -ItemType Directory -Path ([System.IO.Path]::GetDirectoryName($local)) -Force | Out-Null
        New-Item -ItemType Directory -Path ([System.IO.Path]::GetDirectoryName($remote)) -Force | Out-Null
        [System.IO.File]::WriteAllText($local, 'base', [System.Text.Encoding]::UTF8)
        [System.IO.File]::WriteAllText($remote, 'base', [System.Text.Encoding]::UTF8)
        $baseline = (Get-CloudCartridgeSaveFingerprint -Path $local).sha256

        [System.IO.File]::WriteAllText($local, 'local-progress', [System.Text.Encoding]::UTF8)
        (Get-Item -LiteralPath $local).LastWriteTimeUtc = [DateTime]::UtcNow.AddDays(-30)
        (Get-Item -LiteralPath $remote).LastWriteTimeUtc = [DateTime]::UtcNow.AddDays(30)
        $localChanged = Get-CloudCartridgeSaveDecision -LocalPath $local -RemotePath $remote -BaselineSha256 $baseline
        Assert-True ($localChanged.decision -eq 'upload_versioned') 'Relogio venceu hash na decisao local.'

        [System.IO.File]::WriteAllText($remote, 'remote-progress', [System.Text.Encoding]::UTF8)
        $conflict = Get-CloudCartridgeSaveDecision -LocalPath $local -RemotePath $remote -BaselineSha256 $baseline
        Assert-True ($conflict.decision -eq 'conflict') 'Duas alteracoes nao geraram conflito.'
    }

    Invoke-Test 'Save Guardian preserves both sides of a conflict' {
        $guardianRoot = Join-Path $tempRoot 'guardian-conflict'
        $localRoot = Join-Path $guardianRoot 'local'
        $remoteRoot = Join-Path $guardianRoot 'remote'
        $historyRoot = Join-Path $guardianRoot 'history'
        $manifestPath = Join-Path $guardianRoot 'manifest.json'
        $local = Join-Path $localRoot 'game.srm'
        $remote = Join-Path $remoteRoot 'game.srm'
        New-Item -ItemType Directory -Path $localRoot, $remoteRoot -Force | Out-Null
        [System.IO.File]::WriteAllText($local, 'base', [System.Text.Encoding]::UTF8)
        [System.IO.File]::WriteAllText($remote, 'base', [System.Text.Encoding]::UTF8)
        $seed = Invoke-CloudCartridgeSaveReconcile -SaveKey 'game|core|region' -LocalPath $local -RemotePath $remote -LocalRoot $localRoot -RemoteRoot $remoteRoot -ManifestPath $manifestPath -HistoryRoot $historyRoot -Apply
        Assert-True ($seed.applied -and $seed.decision -eq 'in_sync') 'Manifesto inicial nao foi confirmado.'

        [System.IO.File]::WriteAllText($local, 'local-progress', [System.Text.Encoding]::UTF8)
        [System.IO.File]::WriteAllText($remote, 'remote-progress', [System.Text.Encoding]::UTF8)
        $preview = Invoke-CloudCartridgeSaveReconcile -SaveKey 'game|core|region' -LocalPath $local -RemotePath $remote -LocalRoot $localRoot -RemoteRoot $remoteRoot -ManifestPath $manifestPath -HistoryRoot $historyRoot
        Assert-True (-not $preview.applied -and $preview.decision -eq 'conflict') 'Preview nao detectou conflito.'
        $applied = Invoke-CloudCartridgeSaveReconcile -SaveKey 'game|core|region' -LocalPath $local -RemotePath $remote -LocalRoot $localRoot -RemoteRoot $remoteRoot -ManifestPath $manifestPath -HistoryRoot $historyRoot -Apply
        Assert-True ($applied.action -eq 'conflict_preserved' -and @($applied.preserved).Count -eq 2) 'Conflito nao preservou os dois lados.'
        Assert-True ((Get-Content -LiteralPath $local -Raw) -eq 'local-progress') 'Conflito sobrescreveu o save local.'
        Assert-True ((Get-Content -LiteralPath $remote -Raw) -eq 'remote-progress') 'Conflito sobrescreveu o save remoto.'
        foreach ($snapshot in $applied.preserved) { Assert-True (Test-Path -LiteralPath $snapshot -PathType Leaf) 'Snapshot de conflito ausente.' }
    }

    Invoke-Test 'Save doctor detects RetroArch path changes and legacy save' {
        $doctorRoot = Join-Path $tempRoot 'save-doctor'
        $oldSaveRoot = Join-Path $doctorRoot 'old-saves'
        $newSaveRoot = Join-Path $doctorRoot 'new-saves'
        $baseConfig = Join-Path $doctorRoot 'retroarch.cfg'
        $overrideConfig = Join-Path $doctorRoot 'game.cfg'
        New-Item -ItemType Directory -Path $oldSaveRoot, $newSaveRoot -Force | Out-Null
        [System.IO.File]::WriteAllText($baseConfig, "savefile_directory = `"$oldSaveRoot`"`nsort_savefiles_enable = `"false`"", [System.Text.Encoding]::UTF8)
        [System.IO.File]::WriteAllText($overrideConfig, "savefile_directory = `"$newSaveRoot`"`nsort_savefiles_enable = `"true`"", [System.Text.Encoding]::UTF8)
        $settings = Read-CloudCartridgeRetroArchSaveSettings -ConfigPaths @($baseConfig, $overrideConfig)
        Assert-True ($settings.savefile_directory -eq $newSaveRoot -and $settings.sort_savefiles_enable) 'Override efetivo do RetroArch nao prevaleceu.'

        $legacySave = Join-Path $oldSaveRoot 'Fixture Game.srm'
        [System.IO.File]::WriteAllText($legacySave, 'legacy-progress', [System.Text.Encoding]::UTF8)
        $report = Find-CloudCartridgeSaveCandidates -GameName 'Fixture Game' -CurrentDirectories @($newSaveRoot) -LegacyDirectories @($oldSaveRoot)
        Assert-True ($report.status -eq 'found_legacy_save' -and $report.path_changed) 'Save legado nao foi reconhecido apos mudanca de caminho.'
        Assert-True (@($report.candidates).Count -eq 1 -and $report.candidates[0].path -eq $legacySave) 'Candidato legado incorreto.'

        $cliOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'CloudCartridge.ps1') save doctor --game-name 'Fixture Game' --current-dir $newSaveRoot --legacy-dir $oldSaveRoot --json 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "CLI save doctor falhou: $($cliOutput -join ' ')"
        $cliReport = ($cliOutput -join "`n") | ConvertFrom-Json
        Assert-True ($cliReport.status -eq 'found_legacy_save' -and $cliReport.path_changed) 'CLI save doctor nao reportou mudanca de caminho.'
    }

    Invoke-Test 'RetroArch override chain resolves game-specific save path' {
        $overrideRoot = Join-Path $tempRoot 'override-chain'
        $baseConfig = Join-Path $overrideRoot 'retroarch.cfg'
        $coreRoot = Join-Path $overrideRoot 'config\Test Core'
        New-Item -ItemType Directory -Path $coreRoot -Force | Out-Null
        $paths = @('base-saves', 'core-saves', 'directory-saves', 'game-saves') | ForEach-Object { Join-Path $overrideRoot $_ }
        [System.IO.File]::WriteAllText($baseConfig, "savefile_directory = `"$($paths[0])`"", [System.Text.Encoding]::UTF8)
        [System.IO.File]::WriteAllText((Join-Path $coreRoot 'Test Core.cfg'), "savefile_directory = `"$($paths[1])`"", [System.Text.Encoding]::UTF8)
        [System.IO.File]::WriteAllText((Join-Path $coreRoot 'Roms.cfg'), "savefile_directory = `"$($paths[2])`"", [System.Text.Encoding]::UTF8)
        [System.IO.File]::WriteAllText((Join-Path $coreRoot 'Fixture Game.cfg'), "savefile_directory = `"$($paths[3])`"", [System.Text.Encoding]::UTF8)
        $chain = @(Get-CloudCartridgeRetroArchConfigChain -BaseConfigPath $baseConfig -CoreName 'Test Core' -ContentDirectoryName 'Roms' -GameName 'Fixture Game')
        $effective = Read-CloudCartridgeRetroArchSaveSettings -ConfigPaths $chain
        Assert-True ($chain.Count -eq 4 -and $effective.savefile_directory -eq $paths[3]) 'Override por jogo nao prevaleceu.'
    }

    Invoke-Test 'Save identity detects core change and incompatible format' {
        $previous = [PSCustomObject]@{ game_id = 'SLUS-00001'; emulator = 'RetroArch'; core_name = 'Core A'; core_version = '1.0'; region = 'US'; format = 'srm' }
        $renamed = [PSCustomObject]@{ game_id = 'SLUS-00001'; emulator = 'RetroArch'; core_name = 'Core B'; core_version = '1.1'; region = 'US'; format = 'srm' }
        $coreChange = Compare-CloudCartridgeSaveIdentity -Previous $previous -Current $renamed
        Assert-True ($coreChange.status -eq 'core_changed' -and $coreChange.copy_migration_allowed -and $coreChange.requires_read_test) 'Mudanca de core nao foi classificada para migracao testada.'
        $otherRegion = [PSCustomObject]@{ game_id = 'SLES-00001'; emulator = 'RetroArch'; core_name = 'Core B'; core_version = '1.1'; region = 'EU'; format = 'mcd' }
        $incompatible = Compare-CloudCartridgeSaveIdentity -Previous $previous -Current $otherRegion
        Assert-True ($incompatible.status -eq 'format_incompatible' -and -not $incompatible.copy_migration_allowed) 'Regiao/formato incompativel foi aceito.'
    }

    Invoke-Test 'Explicit save restore previews and backs up current version' {
        $restoreRoot = Join-Path $tempRoot 'restore-version'
        $historyRoot = Join-Path $restoreRoot 'history'
        $versionRoot = Join-Path $historyRoot 'restore-game'
        $destinationRoot = Join-Path $restoreRoot 'current'
        $versionPath = Join-Path $versionRoot 'selected.srm'
        $destinationPath = Join-Path $destinationRoot 'game.srm'
        New-Item -ItemType Directory -Path $versionRoot, $destinationRoot -Force | Out-Null
        [System.IO.File]::WriteAllText($versionPath, 'selected-progress', [System.Text.Encoding]::UTF8)
        [System.IO.File]::WriteAllText($destinationPath, 'current-progress', [System.Text.Encoding]::UTF8)
        $versions = @(Get-CloudCartridgeSaveVersions -HistoryRoot $historyRoot -SaveKey 'restore-game')
        Assert-True ($versions.Count -eq 1 -and $versions[0].path -eq $versionPath) 'Versao selecionavel nao foi listada.'
        $preview = Restore-CloudCartridgeSaveVersion -VersionPath $versionPath -HistoryRoot $historyRoot -DestinationPath $destinationPath -DestinationRoot $destinationRoot -SaveKey 'restore-game'
        Assert-True ($preview.dry_run -and (Get-Content -LiteralPath $destinationPath -Raw) -eq 'current-progress') 'Preview alterou save atual.'
        $cliOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'CloudCartridge.ps1') save restore --version $versionPath --history $historyRoot --destination $destinationPath --destination-root $destinationRoot --key restore-game --json 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "CLI save restore falhou: $($cliOutput -join ' ')"
        $cliPreview = ($cliOutput -join "`n") | ConvertFrom-Json
        Assert-True ($cliPreview.dry_run -and -not $cliPreview.applied -and (Get-Content -LiteralPath $destinationPath -Raw) -eq 'current-progress') 'CLI restore alterou save sem --yes.'
        $restored = Restore-CloudCartridgeSaveVersion -VersionPath $versionPath -HistoryRoot $historyRoot -DestinationPath $destinationPath -DestinationRoot $destinationRoot -SaveKey 'restore-game' -Apply
        Assert-True ($restored.applied -and (Get-Content -LiteralPath $destinationPath -Raw) -eq 'selected-progress') 'Versao selecionada nao foi restaurada.'
        Assert-True (Test-Path -LiteralPath $restored.backup_path -PathType Leaf) 'Backup anterior a restauracao ausente.'
        Assert-True ((Get-Content -LiteralPath $restored.backup_path -Raw) -eq 'current-progress') 'Backup anterior a restauracao incorreto.'
    }

    Invoke-Test 'Save lock blocks concurrency and recovers dead owner' {
        $lockRoot = Join-Path $tempRoot 'save-locks'
        $first = Enter-CloudCartridgeSaveLock -LockRoot $lockRoot -SaveKey 'game|core|region'
        Assert-True $first.acquired 'Primeiro lock nao foi adquirido.'
        $second = Enter-CloudCartridgeSaveLock -LockRoot $lockRoot -SaveKey 'game|core|region'
        Assert-True (-not $second.acquired) 'Segundo processo logico furou o lock.'
        Assert-True (-not (Exit-CloudCartridgeSaveLock -LockPath $first.lock_path -Token 'token-incorreto')) 'Token incorreto liberou lock.'
        Assert-True (Exit-CloudCartridgeSaveLock -LockPath $first.lock_path -Token $first.token) 'Dono nao liberou lock.'

        $stale = Enter-CloudCartridgeSaveLock -LockRoot $lockRoot -SaveKey 'stale-save'
        $stalePayload = [PSCustomObject]@{ token = $stale.token; owner_pid = 2147483646; acquired_utc = [DateTime]::UtcNow.AddDays(-1).ToString('o'); save_key = 'stale-save' }
        [System.IO.File]::WriteAllText($stale.lock_path, ($stalePayload | ConvertTo-Json -Compress), [System.Text.Encoding]::UTF8)
        $recovered = Enter-CloudCartridgeSaveLock -LockRoot $lockRoot -SaveKey 'stale-save'
        Assert-True ($recovered.acquired -and $recovered.recovered_stale) 'Lock de PID morto nao foi recuperado.'
        Assert-True (Exit-CloudCartridgeSaveLock -LockPath $recovered.lock_path -Token $recovered.token) 'Lock recuperado nao foi liberado.'
    }

    Invoke-Test 'Native RetroArch sync conflict is blocked' {
        $syncConfig = Join-Path $tempRoot 'native-sync.cfg'
        [System.IO.File]::WriteAllText($syncConfig, "cloud_sync_enable = `"true`"`ncloud_sync_sync_saves = `"true`"", [System.Text.Encoding]::UTF8)
        $conflict = Get-CloudCartridgeNativeSaveSyncState -ConfigPaths @($syncConfig) -CloudCartridgeSyncEnabled $true
        Assert-True ($conflict.conflict -and $conflict.action -eq 'block_double_sync') 'Dois motores de sync foram aceitos.'
        $nativeOnly = Get-CloudCartridgeNativeSaveSyncState -ConfigPaths @($syncConfig) -CloudCartridgeSyncEnabled $false
        Assert-True (-not $nativeOnly.conflict) 'Sync nativo isolado foi marcado como conflito.'

        [System.IO.File]::WriteAllText($syncConfig, "cloud_sync_enable = `"false`"`ncloud_sync_sync_saves = `"true`"", [System.Text.Encoding]::UTF8)
        $masterDisabled = Get-CloudCartridgeNativeSaveSyncState -ConfigPaths @($syncConfig) -CloudCartridgeSyncEnabled $true
        Assert-True (-not $masterDisabled.native_sync_enabled -and -not $masterDisabled.conflict) 'Opcao subordinada criou conflito com o Cloud Sync mestre desativado.'
        [System.IO.File]::WriteAllText($syncConfig, "cloud_sync_enable = `"true`"`ncloud_sync_sync_saves = `"true`"", [System.Text.Encoding]::UTF8)

        $guardRoot = Join-Path $tempRoot 'guarded-sync'
        $localRoot = Join-Path $guardRoot 'local'
        $remoteRoot = Join-Path $guardRoot 'remote'
        $localSave = Join-Path $localRoot 'game.srm'
        $remoteSave = Join-Path $remoteRoot 'game.srm'
        New-Item -ItemType Directory -Path $localRoot, $remoteRoot -Force | Out-Null
        [System.IO.File]::WriteAllText($localSave, 'progress', [System.Text.Encoding]::UTF8)
        $blocked = $false
        try {
            Invoke-CloudCartridgeSaveReconcileGuarded -SaveKey 'guarded' -LocalPath $localSave -RemotePath $remoteSave -LocalRoot $localRoot -RemoteRoot $remoteRoot -ManifestPath (Join-Path $guardRoot 'manifest.json') -HistoryRoot (Join-Path $guardRoot 'history') -RetroArchConfigPaths @($syncConfig) -CloudCartridgeSyncEnabled $true -Apply | Out-Null
        } catch { $blocked = $true }
        Assert-True $blocked 'Reconciliacao ignorou conflito de dois motores.'
        Assert-True (-not (Test-Path -LiteralPath $remoteSave)) 'Bloqueio ainda gravou save remoto.'

        $allowed = Invoke-CloudCartridgeSaveReconcileGuarded -SaveKey 'guarded' -LocalPath $localSave -RemotePath $remoteSave -LocalRoot $localRoot -RemoteRoot $remoteRoot -ManifestPath (Join-Path $guardRoot 'manifest.json') -HistoryRoot (Join-Path $guardRoot 'history') -RetroArchConfigPaths @($syncConfig) -CloudCartridgeSyncEnabled $false -Apply
        Assert-True ($allowed.applied -and (Test-Path -LiteralPath $remoteSave)) 'Reconciliacao segura nao foi aplicada.'
        Assert-True (@(Get-ChildItem -LiteralPath (Join-Path $guardRoot '.save-locks') -Filter '*.lock' -ErrorAction SilentlyContinue).Count -eq 0) 'Lock permaneceu apos reconciliacao.'
    }

    Invoke-Test 'Offline save queue is durable and resumes when remote returns' {
        $queueRoot = Join-Path $tempRoot 'offline-save-queue'
        $localRoot = Join-Path $queueRoot 'local'
        $remoteRoot = Join-Path $queueRoot 'remote-offline'
        $localSave = Join-Path $localRoot 'game.srm'
        $remoteSave = Join-Path $remoteRoot 'game.srm'
        $queuePath = Join-Path $queueRoot 'save-jobs.json'
        New-Item -ItemType Directory -Path $localRoot -Force | Out-Null
        [System.IO.File]::WriteAllText($localSave, 'offline-progress', [System.Text.Encoding]::UTF8)
        $arguments = @{
            QueuePath = $queuePath; SaveKey = 'offline-game'; LocalPath = $localSave; RemotePath = $remoteSave
            LocalRoot = $localRoot; RemoteRoot = $remoteRoot; ManifestPath = (Join-Path $queueRoot 'manifest.json')
            HistoryRoot = (Join-Path $queueRoot 'history')
        }
        $first = Add-CloudCartridgeSaveSyncJob @arguments
        $duplicate = Add-CloudCartridgeSaveSyncJob @arguments
        Assert-True (-not $first.deduplicated -and $duplicate.deduplicated) 'Fila offline nao deduplicou o save.'

        $offline = @(Invoke-CloudCartridgeSaveSyncQueue -QueuePath $queuePath)
        Assert-True ($offline.Count -eq 1 -and $offline[0].state -eq 'queued' -and $offline[0].last_error -eq 'remote_offline') 'Job offline nao permaneceu pendente.'
        Assert-True (-not (Test-Path -LiteralPath $remoteSave)) 'Fila offline gravou em destino indisponivel.'
        $cliPreviewOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'CloudCartridge.ps1') save sync --queue $queuePath --json 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "CLI save sync falhou: $($cliPreviewOutput -join ' ')"
        $cliPreview = ($cliPreviewOutput -join "`n") | ConvertFrom-Json
        Assert-True ($cliPreview.dry_run -and -not $cliPreview.applied -and @($cliPreview.pending).Count -eq 1) 'CLI processou fila sem --yes.'

        New-Item -ItemType Directory -Path $remoteRoot -Force | Out-Null
        $resumed = @(Invoke-CloudCartridgeSaveSyncQueue -QueuePath $queuePath)
        Assert-True ($resumed.Count -eq 1 -and $resumed[0].state -eq 'completed') 'Job nao retomou quando o remoto voltou.'
        Assert-True ((Get-Content -LiteralPath $remoteSave -Raw) -eq 'offline-progress') 'Save retomado chegou com conteudo incorreto.'
        $persisted = @(Get-CloudCartridgeSaveSyncJobs -QueuePath $queuePath)
        Assert-True ($persisted.Count -eq 1 -and $persisted[0].attempts -eq 2) 'Estado duravel da fila incorreto.'
    }

    Invoke-Test 'Playlist merge is idempotent and preserves customizations' {
        $playlistRoot = Join-Path $tempRoot 'playlist-merge'
        $romRoot = Join-Path $playlistRoot 'roms'
        $playlistPath = Join-Path $playlistRoot 'Fixture System.lpl'
        New-Item -ItemType Directory -Path $romRoot -Force | Out-Null
        $existingRom = Join-Path $romRoot 'Existing Game.zip'
        $newRom = Join-Path $romRoot 'New Game.zip'
        [System.IO.File]::WriteAllBytes($existingRom, [byte[]](1))
        [System.IO.File]::WriteAllBytes($newRom, [byte[]](2))
        $existing = [PSCustomObject][ordered]@{
            version = '1.5'; default_core_path = 'custom-core.dll'; default_core_name = 'Custom Core'
            custom_root_setting = 'keep-me'
            items = @([PSCustomObject][ordered]@{ path = $existingRom; label = 'My Custom Label'; core_path = 'special-core.dll'; core_name = 'Special Core'; crc32 = 'ABCD'; db_name = 'Custom.lpl'; custom_item_setting = 'keep-item' })
        }
        Write-CloudCartridgeJsonAtomic -InputObject $existing -Path $playlistPath -Depth 10
        $candidates = @(Get-CloudCartridgeRomCandidates -RomRoot $romRoot)
        $preview = Merge-CloudCartridgePlaylist -PlaylistPath $playlistPath -DiscoveredItems $candidates -DefaultCorePath 'default.dll' -DefaultCoreName 'Default Core'
        Assert-True ($preview.added -eq 1 -and -not $preview.applied) 'Preview da playlist incorreto.'
        $first = Merge-CloudCartridgePlaylist -PlaylistPath $playlistPath -DiscoveredItems $candidates -DefaultCorePath 'default.dll' -DefaultCoreName 'Default Core' -Apply
        $firstHash = (Get-FileHash -LiteralPath $playlistPath -Algorithm SHA256).Hash
        $second = Merge-CloudCartridgePlaylist -PlaylistPath $playlistPath -DiscoveredItems $candidates -DefaultCorePath 'default.dll' -DefaultCoreName 'Default Core' -Apply
        $secondHash = (Get-FileHash -LiteralPath $playlistPath -Algorithm SHA256).Hash
        $after = Get-Content -LiteralPath $playlistPath -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert-True ($first.added -eq 1 -and $second.added -eq 0 -and $firstHash -eq $secondHash) 'Duas varreduras mudaram o resultado.'
        Assert-True ($after.custom_root_setting -eq 'keep-me') 'Configuracao customizada da playlist foi perdida.'
        $kept = @($after.items | Where-Object { $_.path -eq $existingRom })[0]
        Assert-True ($kept.label -eq 'My Custom Label' -and $kept.custom_item_setting -eq 'keep-item' -and $kept.core_path -eq 'special-core.dll') 'Entrada customizada foi reescrita.'
        $cliOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'CloudCartridge.ps1') playlist sync --rom-root $romRoot --playlist $playlistPath --json 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "CLI playlist sync falhou: $($cliOutput -join ' ')"
        $cliPreview = ($cliOutput -join "`n") | ConvertFrom-Json
        Assert-True ($cliPreview.dry_run -and -not $cliPreview.applied -and $cliPreview.added -eq 0) 'CLI playlist nao respeitou preview/idempotencia.'
    }

    Invoke-Test 'M3U hides only referenced discs' {
        $romRoot = Join-Path $tempRoot 'm3u-candidates'
        New-Item -ItemType Directory -Path $romRoot -Force | Out-Null
        $disc1 = Join-Path $romRoot 'Game (Disc 1).chd'
        $disc2 = Join-Path $romRoot 'Game (Disc 2).chd'
        $orphan = Join-Path $romRoot 'Other Game (Disc 2).chd'
        $m3u = Join-Path $romRoot 'Game.m3u'
        foreach ($path in @($disc1, $disc2, $orphan)) { [System.IO.File]::WriteAllBytes($path, [byte[]](1)) }
        [System.IO.File]::WriteAllText($m3u, "Game (Disc 1).chd`nGame (Disc 2).chd", [System.Text.Encoding]::UTF8)
        $candidates = @(Get-CloudCartridgeRomCandidates -RomRoot $romRoot)
        Assert-True (@($candidates | Where-Object { $_.path -eq $m3u }).Count -eq 1) 'Manifesto M3U nao entrou na lista.'
        Assert-True (@($candidates | Where-Object { $_.path -in @($disc1, $disc2) }).Count -eq 0) 'Discos cobertos pelo M3U ficaram duplicados.'
        Assert-True (@($candidates | Where-Object { $_.path -eq $orphan }).Count -eq 1) 'Disco avulso foi ocultado indevidamente.'
    }

    Invoke-Test 'Catalog index reuses unchanged entries' {
        $libraryRoot = Join-Path $tempRoot 'catalog-library'
        $systemRoot = Join-Path $libraryRoot 'Fixture System'
        $indexPath = Join-Path $tempRoot 'catalog-index.json'
        New-Item -ItemType Directory -Path $systemRoot -Force | Out-Null
        $gameA = Join-Path $systemRoot 'Game A.zip'
        $gameB = Join-Path $systemRoot 'Game B.chd'
        [System.IO.File]::WriteAllBytes($gameA, [byte[]](1, 2))
        [System.IO.File]::WriteAllBytes($gameB, [byte[]](3, 4, 5))
        $first = Update-CloudCartridgeCatalogIndex -LibraryRoot $libraryRoot -IndexPath $indexPath -Apply
        $firstHash = (Get-FileHash -LiteralPath $indexPath -Algorithm SHA256).Hash
        $second = Update-CloudCartridgeCatalogIndex -LibraryRoot $libraryRoot -IndexPath $indexPath -Apply
        $secondHash = (Get-FileHash -LiteralPath $indexPath -Algorithm SHA256).Hash
        Assert-True ($first.total -eq 2 -and $second.reused -eq 2 -and $second.updated -eq 0) 'Indice nao reutilizou entradas estaveis.'
        Assert-True ($firstHash -eq $secondHash) 'Indice identico foi regravado.'
        [System.IO.File]::WriteAllBytes($gameB, [byte[]](3, 4, 5, 6))
        $third = Update-CloudCartridgeCatalogIndex -LibraryRoot $libraryRoot -IndexPath $indexPath -Apply
        Assert-True ($third.reused -eq 1 -and $third.updated -eq 1) 'Mudanca incremental nao foi detectada.'
        $inventory = @(Get-CloudCartridgeCatalogInventory -IndexPath $indexPath)
        Assert-True ($inventory.Count -eq 1 -and $inventory[0].system -eq 'Fixture System' -and $inventory[0].titles -eq 2) 'Inventario agregado por sistema incorreto.'
        $cliOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'CloudCartridge.ps1') library inventory --index $indexPath --json 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "CLI library inventory falhou: $($cliOutput -join ' ')"
        $cliInventory = @(($cliOutput -join "`n") | ConvertFrom-Json)
        Assert-True ($cliInventory.Count -eq 1 -and $cliInventory[0].titles -eq 2) 'CLI inventory retornou resumo incorreto.'
    }

    Invoke-Test 'Catalog indexes 20000 titles within safety budget' {
        $largeRoot = Join-Path $tempRoot 'catalog-20k'
        $watch = [System.Diagnostics.Stopwatch]::StartNew()
        for ($systemIndex = 0; $systemIndex -lt 20; $systemIndex++) {
            $systemRoot = Join-Path $largeRoot ("System-{0:D2}" -f $systemIndex)
            New-Item -ItemType Directory -Path $systemRoot -Force | Out-Null
            for ($gameIndex = 0; $gameIndex -lt 1000; $gameIndex++) {
                $stream = [System.IO.File]::Create((Join-Path $systemRoot ("Game-{0:D4}.zip" -f $gameIndex)))
                $stream.Dispose()
            }
        }
        $creationSeconds = $watch.Elapsed.TotalSeconds
        $watch.Restart()
        $result = Update-CloudCartridgeCatalogIndex -LibraryRoot $largeRoot -IndexPath (Join-Path $tempRoot 'catalog-20k.json')
        $scanSeconds = $watch.Elapsed.TotalSeconds
        $watch.Stop()
        Assert-True ($result.total -eq 20000) 'Indice de escala nao contem 20000 titulos.'
        Assert-True ($scanSeconds -lt 60) "Indice de 20000 titulos excedeu 60s: $scanSeconds s (criacao: $creationSeconds s)."
    }

    Invoke-Test 'Thumbnail repair never overwrites custom art' {
        $thumbRoot = Join-Path $tempRoot 'thumbnail-repair'
        New-Item -ItemType Directory -Path $thumbRoot -Force | Out-Null
        $custom = Join-Path $thumbRoot 'Custom Game.png'
        [System.IO.File]::WriteAllBytes($custom, [byte[]](9, 9, 9))
        $items = @([PSCustomObject]@{ label = 'Custom Game' }, [PSCustomObject]@{ label = 'Missing Game' })
        $fetchCounter = [PSCustomObject]@{ Value = 0 }
        $results = @(Repair-CloudCartridgeMissingThumbnails -PlaylistItems $items -ThumbnailDirectory $thumbRoot -Apply -Fetcher {
            param($item, $target)
            $fetchCounter.Value++
            [System.IO.File]::WriteAllBytes($target, [byte[]](137, 80, 78, 71, 13, 10, 26, 10, 0))
            return $true
        })
        Assert-True (($results | Where-Object label -eq 'Custom Game').decision -eq 'preserved_existing') 'Arte customizada nao foi preservada.'
        Assert-True (([System.IO.File]::ReadAllBytes($custom) -join ',') -eq '9,9,9') 'Arte customizada foi sobrescrita.'
        Assert-True (($results | Where-Object label -eq 'Missing Game').decision -eq 'downloaded') 'Thumbnail ausente nao foi reparada.'
        Assert-True ($fetchCounter.Value -eq 1) 'Fetcher foi chamado para arte existente.'
    }

    Invoke-Test 'Official thumbnail downloader validates origin and PNG' {
        $downloadRoot = Join-Path $tempRoot 'thumbnail-download'
        $target = Join-Path $downloadRoot 'Game.png'
        $rejectedOrigin = $false
        try { Invoke-CloudCartridgeThumbnailDownload -Url 'https://example.com/Game.png' -TargetPath $target -WebRequestAction { } | Out-Null } catch { $rejectedOrigin = $true }
        Assert-True $rejectedOrigin 'Downloader aceitou host nao oficial.'
        $invalid = $false
        try {
            Invoke-CloudCartridgeThumbnailDownload -Url 'https://thumbnails.libretro.com/System/Named_Boxarts/Game.png' -TargetPath $target -WebRequestAction { param($url, $path) [System.IO.File]::WriteAllBytes($path, [byte[]](1, 2, 3)) } | Out-Null
        } catch { $invalid = $true }
        Assert-True ($invalid -and -not (Test-Path -LiteralPath $target)) 'Arquivo invalido foi promovido como PNG.'
        $downloaded = Invoke-CloudCartridgeThumbnailDownload -Url 'https://thumbnails.libretro.com/System/Named_Boxarts/Game.png' -TargetPath $target -WebRequestAction { param($url, $path) [System.IO.File]::WriteAllBytes($path, [byte[]](137, 80, 78, 71, 13, 10, 26, 10, 1)) }
        Assert-True ($downloaded.status -eq 'downloaded' -and (Test-Path -LiteralPath $target)) 'PNG oficial valida nao foi promovida.'
        $before = [System.IO.File]::ReadAllBytes($target) -join ','
        $preserved = Invoke-CloudCartridgeThumbnailDownload -Url 'https://thumbnails.libretro.com/System/Named_Boxarts/Game.png' -TargetPath $target -WebRequestAction { throw 'Nao deveria baixar novamente.' }
        Assert-True ($preserved.status -eq 'preserved_existing' -and ([System.IO.File]::ReadAllBytes($target) -join ',') -eq $before) 'Downloader sobrescreveu thumbnail existente.'
    }

    Invoke-Test 'Host enforces five guests, credentials and save isolation' {
        $hostRoot = Join-Path $tempRoot 'private-host'
        $databasePath = Join-Path $hostRoot 'admin\users.json'
        $profiles = @()
        for ($index = 1; $index -le 5; $index++) {
            $profiles += New-CloudCartridgeHostProfile -DatabasePath $databasePath -DataRoot $hostRoot -DisplayName "Guest $index" -ProfileCode ("USR{0:D5}" -f $index)
        }
        $sixthDenied = $false
        try { New-CloudCartridgeHostProfile -DatabasePath $databasePath -DataRoot $hostRoot -DisplayName 'Guest 6' -ProfileCode 'USR00006' | Out-Null } catch { $sixthDenied = $true }
        Assert-True $sixthDenied 'Sexto convidado ativo foi aceito.'
        $databaseText = Get-Content -LiteralPath $databasePath -Raw -Encoding UTF8
        Assert-True (-not $databaseText.Contains($profiles[0].recovery_key) -and -not $databaseText.Contains($profiles[0].device_token)) 'Segredo foi persistido em texto puro.'
        Assert-True (Test-CloudCartridgeHostDeviceCredential -DatabasePath $databasePath -ProfileId $profiles[0].profile_id -DeviceToken $profiles[0].device_token) 'Credencial valida foi recusada.'
        Assert-True (-not (Test-CloudCartridgeHostDeviceCredential -DatabasePath $databasePath -ProfileId $profiles[0].profile_id -DeviceToken $profiles[0].profile_code)) 'Codigo curto autenticou como segredo.'
        Assert-True (-not (Test-CloudCartridgeHostDeviceCredential -DatabasePath $databasePath -ProfileId $profiles[1].profile_id -DeviceToken $profiles[0].device_token)) 'Token do usuario A autenticou usuario B.'
        $ownPath = Get-CloudCartridgeAuthorizedSavePath -DatabasePath $databasePath -DataRoot $hostRoot -ProfileId $profiles[0].profile_id -DeviceToken $profiles[0].device_token -RelativePath 'retroarch\game.srm'
        Assert-True ($ownPath.StartsWith($profiles[0].save_root, [System.StringComparison]::OrdinalIgnoreCase)) 'Save autorizado saiu do perfil.'
        $traversalDenied = $false
        try { Get-CloudCartridgeAuthorizedSavePath -DatabasePath $databasePath -DataRoot $hostRoot -ProfileId $profiles[0].profile_id -DeviceToken $profiles[0].device_token -RelativePath '..\other\game.srm' | Out-Null } catch { $traversalDenied = $true }
        Assert-True $traversalDenied 'Traversal escapou da pasta privada.'
        $recoveryDenied = $false
        try { New-CloudCartridgeRecoveredDevice -DatabasePath $databasePath -ProfileCode $profiles[0].profile_code -RecoveryKey 'wrong-key' | Out-Null } catch { $recoveryDenied = $true }
        Assert-True $recoveryDenied 'Recovery key incorreta foi aceita.'
        $recovered = New-CloudCartridgeRecoveredDevice -DatabasePath $databasePath -ProfileCode $profiles[0].profile_code -RecoveryKey $profiles[0].recovery_key
        Assert-True (Test-CloudCartridgeHostDeviceCredential -DatabasePath $databasePath -ProfileId $profiles[0].profile_id -DeviceToken $recovered.device_token) 'Novo dispositivo recuperado nao autenticou.'
        $saveRootBeforeRevoke = $profiles[0].save_root
        $null = Revoke-CloudCartridgeHostProfile -DatabasePath $databasePath -ProfileCode $profiles[0].profile_code
        Assert-True (-not (Test-CloudCartridgeHostDeviceCredential -DatabasePath $databasePath -ProfileId $profiles[0].profile_id -DeviceToken $profiles[0].device_token)) 'Perfil revogado ainda autenticou.'
        Assert-True (Test-Path -LiteralPath $saveRootBeforeRevoke -PathType Container) 'Revogacao apagou saves.'
        $replacement = New-CloudCartridgeHostProfile -DatabasePath $databasePath -DataRoot $hostRoot -DisplayName 'Replacement' -ProfileCode 'USR00006'
        Assert-True ($replacement.profile_id -ne $profiles[0].profile_id) 'Novo slot reutilizou UUID revogado.'
    }

    Invoke-Test 'Host invite is single-use and client secrets use DPAPI' {
        $hostRoot = Join-Path $tempRoot 'invite-host'
        $databasePath = Join-Path $hostRoot 'admin\users.json'
        $invite = New-CloudCartridgeHostInvite -DatabasePath $databasePath -DisplayName 'Invited User' -ProfileCode 'INVITE01'
        $databaseText = Get-Content -LiteralPath $databasePath -Raw -Encoding UTF8
        Assert-True (-not $databaseText.Contains($invite.invite_token)) 'Token de convite foi persistido em texto puro.'
        $noTokenDenied = $false
        try { Use-CloudCartridgeHostInvite -DatabasePath $databasePath -DataRoot $hostRoot -InviteToken '' | Out-Null } catch { $noTokenDenied = $true }
        Assert-True $noTokenDenied 'Instalador sem token criou perfil.'
        $profile = Use-CloudCartridgeHostInvite -DatabasePath $databasePath -DataRoot $hostRoot -InviteToken $invite.invite_token
        Assert-True (-not (Test-CloudCartridgeHostDeviceCredential -DatabasePath $databasePath -ProfileId $profile.profile_id -DeviceToken $profile.device_token)) 'Dispositivo autenticou antes de confirmar recovery key.'
        $wrongConfirmationDenied = $false
        try { Confirm-CloudCartridgeRecoveryKey -DatabasePath $databasePath -ProfileId $profile.profile_id -RecoveryKey 'wrong-key' | Out-Null } catch { $wrongConfirmationDenied = $true }
        Assert-True $wrongConfirmationDenied 'Recovery key incorreta confirmou onboarding.'
        $confirmation = Confirm-CloudCartridgeRecoveryKey -DatabasePath $databasePath -ProfileId $profile.profile_id -RecoveryKey $profile.recovery_key
        Assert-True ($confirmation.confirmed -and (Test-CloudCartridgeHostDeviceCredential -DatabasePath $databasePath -ProfileId $profile.profile_id -DeviceToken $profile.device_token)) 'Dispositivo nao ativou apos confirmacao correta.'
        $reuseDenied = $false
        try { Use-CloudCartridgeHostInvite -DatabasePath $databasePath -DataRoot $hostRoot -InviteToken $invite.invite_token | Out-Null } catch { $reuseDenied = $true }
        Assert-True $reuseDenied 'Convite foi reutilizado.'
        $dpapiPath = Join-Path $tempRoot 'client-dpapi.json'
        $dpapiWorked = $true
        try { Save-CloudCartridgeClientCredential -CredentialPath $dpapiPath -ProfileId $profile.profile_id -ProfileCode $profile.profile_code -DeviceToken $profile.device_token -RecoveryKey $profile.recovery_key | Out-Null } catch { $dpapiWorked = $false }
        if ($dpapiWorked) {
            $dpapiLoaded = Get-CloudCartridgeClientCredential -CredentialPath $dpapiPath
            Assert-True ($dpapiLoaded.device_token -eq $profile.device_token) 'DPAPI real nao fez roundtrip.'
        } else {
            Assert-True (-not (Test-Path -LiteralPath $dpapiPath)) 'Falha de DPAPI deixou arquivo parcial.'
        }
        $credentialPath = Join-Path $tempRoot 'client-credential.json'
        $testProtect = { param($value) 'fixture:' + [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($value)) }
        $testUnprotect = { param($value) [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($value.Substring(8))) }
        $saved = Save-CloudCartridgeClientCredential -CredentialPath $credentialPath -ProfileId $profile.profile_id -ProfileCode $profile.profile_code -DeviceToken $profile.device_token -RecoveryKey $profile.recovery_key -ProtectAction $testProtect
        Assert-True $saved.saved 'Credencial local nao foi salva.'
        $credentialText = Get-Content -LiteralPath $credentialPath -Raw -Encoding UTF8
        Assert-True (-not $credentialText.Contains($profile.device_token) -and -not $credentialText.Contains($profile.recovery_key)) 'DPAPI deixou segredo em texto puro.'
        $loaded = Get-CloudCartridgeClientCredential -CredentialPath $credentialPath -UnprotectAction $testUnprotect
        Assert-True ($loaded.device_token -eq $profile.device_token -and $loaded.recovery_key -eq $profile.recovery_key) 'DPAPI nao recuperou credenciais do usuario atual.'
        $monitorOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'CloudCartridge.ps1') host monitor --database $databasePath --json 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "CLI host monitor falhou: $($monitorOutput -join ' ')"
        $monitor = ($monitorOutput -join "`n") | ConvertFrom-Json
        Assert-True ($monitor.active_guests -eq 1 -and $monitor.free_slots -eq 4) 'Monitor do Host retornou capacidade incorreta.'
        $databaseHash = (Get-FileHash -LiteralPath $databasePath -Algorithm SHA256).Hash
        $invitePreviewOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'CloudCartridge.ps1') host users invite --name Preview --code PREVIEW1 --database $databasePath --json 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "CLI invite preview falhou: $($invitePreviewOutput -join ' ')"
        $invitePreview = ($invitePreviewOutput -join "`n") | ConvertFrom-Json
        Assert-True ($invitePreview.dry_run -and -not $invitePreview.applied -and (Get-FileHash -LiteralPath $databasePath -Algorithm SHA256).Hash -eq $databaseHash) 'Preview de convite alterou o banco.'

        $pendingRoot = Join-Path $tempRoot 'pending-invites'
        $pendingDb = Join-Path $pendingRoot 'users.json'
        for ($index = 1; $index -le 5; $index++) { $null = New-CloudCartridgeHostInvite -DatabasePath $pendingDb -DisplayName "Pending $index" -ProfileCode ("PND{0:D5}" -f $index) }
        $pendingSixthDenied = $false
        try { New-CloudCartridgeHostInvite -DatabasePath $pendingDb -DisplayName 'Pending 6' -ProfileCode 'PND00006' | Out-Null } catch { $pendingSixthDenied = $true }
        Assert-True $pendingSixthDenied 'Convites pendentes excederam cinco vagas.'
    }

    Invoke-Test 'Host API authenticates, isolates, rate-limits and rejects replay' {
        $hostRoot = Join-Path $tempRoot 'host-api'
        $databasePath = Join-Path $hostRoot 'admin\users.json'
        $userA = New-CloudCartridgeHostProfile -DatabasePath $databasePath -DataRoot $hostRoot -DisplayName 'User A' -ProfileCode 'APIUSERA'
        $userB = New-CloudCartridgeHostProfile -DatabasePath $databasePath -DataRoot $hostRoot -DisplayName 'User B' -ProfileCode 'APIUSERB'
        $unauthorized = Invoke-CloudCartridgeHostApiRequest -Method GET -Path '/v1/profile' -DatabasePath $databasePath -DataRoot $hostRoot -ClientAddress '10.0.0.1'
        Assert-True ($unauthorized.status -eq 401) 'API sem credencial nao foi recusada.'
        $timestamp = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds().ToString()
        $headersA = @{ 'X-Profile-Id' = $userA.profile_id; Authorization = "Bearer $($userA.device_token)"; 'X-Request-Nonce' = 'nonce-user-a-0001'; 'X-Request-Timestamp' = $timestamp }
        $profileResponse = Invoke-CloudCartridgeHostApiRequest -Method GET -Path '/v1/profile' -Headers $headersA -DatabasePath $databasePath -DataRoot $hostRoot -ClientAddress '10.0.0.2'
        Assert-True ($profileResponse.status -eq 200 -and $profileResponse.body.data.profile_id -eq $userA.profile_id) 'API nao retornou o proprio perfil.'
        $replay = Invoke-CloudCartridgeHostApiRequest -Method GET -Path '/v1/profile' -Headers $headersA -DatabasePath $databasePath -DataRoot $hostRoot -ClientAddress '10.0.0.2'
        Assert-True ($replay.status -eq 409 -and $replay.body.code -eq 'replay_detected') 'Replay de nonce nao foi bloqueado.'
        $crossHeaders = @{ 'X-Profile-Id' = $userB.profile_id; Authorization = "Bearer $($userA.device_token)"; 'X-Request-Nonce' = 'nonce-cross-user-01'; 'X-Request-Timestamp' = $timestamp }
        $cross = Invoke-CloudCartridgeHostApiRequest -Method GET -Path '/v1/profile' -Headers $crossHeaders -DatabasePath $databasePath -DataRoot $hostRoot -ClientAddress '10.0.0.3'
        Assert-True ($cross.status -eq 401) 'Token do usuario A acessou perfil B via API.'
        $saveHeaders = @{ 'X-Profile-Id' = $userA.profile_id; Authorization = "Bearer $($userA.device_token)"; 'X-Request-Nonce' = 'nonce-save-user-a1'; 'X-Request-Timestamp' = $timestamp }
        $saveResponse = Invoke-CloudCartridgeHostApiRequest -Method POST -Path '/v1/saves/resolve' -Headers $saveHeaders -Body ([PSCustomObject]@{ relative_path = 'retroarch\game.srm' }) -DatabasePath $databasePath -DataRoot $hostRoot -ClientAddress '10.0.0.2'
        Assert-True ($saveResponse.status -eq 200 -and $saveResponse.body.data.resolved_path.StartsWith($userA.save_root, [System.StringComparison]::OrdinalIgnoreCase)) 'API resolveu save fora do perfil A.'
        $rate1 = Invoke-CloudCartridgeHostApiRequest -Method GET -Path '/health' -DatabasePath $databasePath -DataRoot $hostRoot -ClientAddress '10.0.0.9' -RateLimit 2
        $rate2 = Invoke-CloudCartridgeHostApiRequest -Method GET -Path '/health' -DatabasePath $databasePath -DataRoot $hostRoot -ClientAddress '10.0.0.9' -RateLimit 2
        $rate3 = Invoke-CloudCartridgeHostApiRequest -Method GET -Path '/health' -DatabasePath $databasePath -DataRoot $hostRoot -ClientAddress '10.0.0.9' -RateLimit 2
        Assert-True ($rate1.status -eq 200 -and $rate2.status -eq 200 -and $rate3.status -eq 429) 'Rate limit nao bloqueou excesso.'
        $auditText = Get-Content -LiteralPath (Join-Path $hostRoot 'admin\audit\host-api.jsonl') -Raw -Encoding UTF8
        Assert-True (-not $auditText.Contains($userA.device_token) -and -not $auditText.Contains('nonce-user-a-0001')) 'Audit log vazou token ou nonce.'
    }

    Invoke-Test 'Host listener binds only approved private addresses' {
        Assert-True (Test-CloudCartridgeHostBindAddress -Address '127.0.0.1') 'Loopback foi recusado.'
        Assert-True (-not (Test-CloudCartridgeHostBindAddress -Address '192.168.1.20')) 'LAN foi aceita sem autorizacao.'
        Assert-True (Test-CloudCartridgeHostBindAddress -Address '192.168.1.20' -AllowLan) 'LAN privada autorizada foi recusada.'
        Assert-True (Test-CloudCartridgeHostBindAddress -Address '100.64.1.20' -AllowLan) 'Faixa Tailscale autorizada foi recusada.'
        Assert-True (-not (Test-CloudCartridgeHostBindAddress -Address '8.8.8.8' -AllowLan)) 'Endereco publico foi aceito.'
        Assert-True (-not (Test-CloudCartridgeHostBindAddress -Address '0.0.0.0' -AllowLan)) 'Bind wildcard foi aceito.'

        $listenerRoot = Join-Path $tempRoot 'listener-smoke'
        $portProbe = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
        try {
            $portProbe.Start()
            $port = ([System.Net.IPEndPoint]$portProbe.LocalEndpoint).Port
        } finally { $portProbe.Stop() }
        $serverScript = Join-Path $repoRoot 'CloudCartridge.HostServer.ps1'
        $serverJob = Start-Job -ScriptBlock {
            param($Script, $Root, $Port)
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Script -DatabasePath (Join-Path $Root 'users.json') -DataRoot $Root -ListenAddress '127.0.0.1' -Port $Port -Once
            exit $LASTEXITCODE
        } -ArgumentList $serverScript, $listenerRoot, $port
        try {
            $health = $null
            for ($attempt = 0; $attempt -lt 40 -and $null -eq $health; $attempt++) {
                try { $health = Invoke-RestMethod -Uri "http://127.0.0.1:$port/health" -UseBasicParsing -TimeoutSec 10 } catch { Start-Sleep -Milliseconds 100 }
            }
            $null = Wait-Job -Job $serverJob -Timeout 10
            $serverOutput = Receive-Job -Job $serverJob 2>&1
            Assert-True ($null -ne $health -and $health.ok -and $health.code -eq 'ok') "Listener loopback nao respondeu: $($serverOutput -join ' ')"
            Assert-True ($serverJob.State -eq 'Completed') 'Listener -Once nao encerrou apos responder.'
        } finally { Remove-Job -Job $serverJob -Force -ErrorAction SilentlyContinue }
    }

    Invoke-Test 'MiSTer offline is isolated and compatibility follows installed core' {
        $compatibilityPath = Join-Path $repoRoot 'mister_compatibility.template.json'
        $unauthorized = Get-CloudCartridgeMisterState -HostName 'mister-unknown' -AuthorizedHosts @('mister-home') -ProbeAction { throw 'must not run' }
        Assert-True ($unauthorized.state -eq 'unauthorized' -and -not $unauthorized.connected) 'Host MiSTer nao autorizado foi consultado.'
        $offline = Get-CloudCartridgeMisterState -HostName 'mister-home' -AuthorizedHosts @('mister-home') -ProbeAction { throw 'offline' }
        Assert-True ($offline.state -eq 'offline' -and -not $offline.connected) 'MiSTer offline virou erro global.'
        $pcConfig = Get-CloudCartridgeConfig -ConfigPath (Join-Path $tempRoot 'missing-after-mister.json')
        Assert-True ($pcConfig.retention_days -eq 3) 'MiSTer offline bloqueou operacao local do PC.'
        $connected = Get-CloudCartridgeMisterState -HostName 'mister-home' -AuthorizedHosts @('mister-home') -ProbeAction { [PSCustomObject]@{ connected = $true; cores = @('PSX', 'NES'); free_bytes = 10GB; transport = 'sftp' } }
        Assert-True ($connected.state -eq 'connected' -and $connected.cores.Count -eq 2) 'Probe autorizado nao retornou cores.'
        $pcOnly = Get-CloudCartridgeMisterCompatibility -CompatibilityPath $compatibilityPath -System 'Nintendo - Wii U' -Extension '.wux' -InstalledCores @('PSX')
        Assert-True (-not $pcOnly.compatible -and $pcOnly.state -eq 'pc_only') 'Wii U foi oferecido ao MiSTer.'
        $cliOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'CloudCartridge.ps1') mister compatibility --system 'Nintendo - Wii U' --extension .wux --cores PSX --json 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "CLI MiSTer falhou: $($cliOutput -join ' ')"
        $cliCompatibility = ($cliOutput -join "`n") | ConvertFrom-Json
        Assert-True (-not $cliCompatibility.compatible -and $cliCompatibility.state -eq 'pc_only') 'CLI ofereceu plataforma PC-only ao MiSTer.'
        $psx = Get-CloudCartridgeMisterCompatibility -CompatibilityPath $compatibilityPath -System 'Sony - PlayStation' -Extension '.chd' -InstalledCores @('PSX')
        Assert-True ($psx.compatible -and $psx.folder_per_game) 'PSX CHD com core instalado nao foi aceito.'

        $libraryRoot = Join-Path $tempRoot 'mister-library'
        $source = Join-Path $libraryRoot 'Sony - PlayStation\Fixture Game.chd'
        $remoteRoot = Join-Path $tempRoot 'mister-remote'
        New-Item -ItemType Directory -Path ([System.IO.Path]::GetDirectoryName($source)) -Force | Out-Null
        [System.IO.File]::WriteAllBytes($source, [byte[]](1, 2, 3, 4))
        $offlinePlan = Invoke-CloudCartridgeMisterDistribution -SourcePath $source -LibraryRoot $libraryRoot -System 'Sony - PlayStation' -MisterState $offline -CompatibilityPath $compatibilityPath -RemoteRoot $remoteRoot
        Assert-True ($offlinePlan.state -eq 'offline' -and -not $offlinePlan.pc_operation_blocked) 'MiSTer offline bloqueou o PC.'
        $plan = Invoke-CloudCartridgeMisterDistribution -SourcePath $source -LibraryRoot $libraryRoot -System 'Sony - PlayStation' -MisterState $connected -CompatibilityPath $compatibilityPath -RemoteRoot $remoteRoot
        Assert-True ($plan.state -eq 'planned' -and $plan.destination -like '*Fixture Game\Fixture Game.chd') 'PSX nao planejou pasta individual.'
        $applied = Invoke-CloudCartridgeMisterDistribution -SourcePath $source -LibraryRoot $libraryRoot -System 'Sony - PlayStation' -MisterState $connected -CompatibilityPath $compatibilityPath -RemoteRoot $remoteRoot -Apply -TransferAction {
            param($from, $to)
            New-Item -ItemType Directory -Path ([System.IO.Path]::GetDirectoryName($to)) -Force | Out-Null
            Copy-Item -LiteralPath $from -Destination $to
            return $true
        }
        Assert-True ($applied.state -eq 'transferred' -and (Test-Path -LiteralPath $applied.destination -PathType Leaf)) 'Transferencia MiSTer de fixture falhou.'
        Assert-True ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -eq (Get-FileHash -LiteralPath $applied.destination -Algorithm SHA256).Hash) 'Transferencia MiSTer alterou conteudo.'
    }

    Invoke-Test 'Installer previews, applies and backs up in isolated fixture' {
        $fixture = Join-Path $tempRoot 'installer-fixture'
        New-Item -ItemType Directory -Path $fixture -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $repoRoot 'Setup_CloudROM.ps1'),(Join-Path $repoRoot 'CloudCartridge.Core.psm1') -Destination $fixture
        $drive = Join-Path $fixture 'drive'
        $library = Join-Path $fixture 'library'
        New-Item -ItemType Directory -Path $drive -Force | Out-Null
        $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $fixture 'Setup_CloudROM.ps1'), '-GoogleDrivePath', $drive, '-LocalRomsPath', $library, '-RetroArchPath', (Join-Path $fixture 'retroarch.exe'), '-NonInteractive')
        $previewOutput = & powershell.exe @arguments 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "Preview do instalador falhou: $($previewOutput -join ' ')"
        $preview = ($previewOutput -join "`n") | ConvertFrom-Json
        Assert-True ($preview.dry_run -and -not $preview.applied) 'Preview do instalador incorreta.'
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $fixture 'config.json')) -and -not (Test-Path -LiteralPath $library)) 'Preview do instalador alterou o fixture.'

        $appliedOutput = & powershell.exe @arguments -Apply 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "Aplicacao do instalador falhou: $($appliedOutput -join ' ')"
        $applied = ($appliedOutput -join "`n") | ConvertFrom-Json
        Assert-True ($applied.applied -and (Test-Path -LiteralPath $library -PathType Container)) 'Instalador nao criou configuracao isolada.'
        $secondOutput = & powershell.exe @arguments -Apply 2>&1
        $second = ($secondOutput -join "`n") | ConvertFrom-Json
        Assert-True ($LASTEXITCODE -eq 0 -and $second.backup_path -and (Test-Path -LiteralPath $second.backup_path -PathType Leaf)) 'Atualizacao do instalador nao criou backup.'
    }

    Invoke-Test 'Host monitor is sanitized and works once' {
        $databasePath = Join-Path $tempRoot 'monitor\users.json'
        $database = [PSCustomObject]@{ schema_version = 1; profiles = @([PSCustomObject]@{ profile_id = [Guid]::NewGuid().ToString(); profile_code = 'ARTHUR01'; display_name = 'Arthur'; active = $true; devices = @([PSCustomObject]@{ active = $true; token_hash = 'TOKEN_NAO_EXIBIR' }); created_utc = [DateTime]::UtcNow.ToString('o'); revoked_utc = $null; recovery_verifier = 'VERIFICADOR_NAO_EXIBIR' }); invites = @() }
        Write-CloudCartridgeJsonAtomic -InputObject $database -Path $databasePath -Depth 8
        $monitorOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'CloudCartridge.HostMonitor.ps1') -DatabasePath $databasePath -Once -NoColor 2>&1
        $text = $monitorOutput -join "`n"
        Assert-True ($LASTEXITCODE -eq 0 -and $text -match 'Arthur' -and $text -match '1/5') "Monitor incompleto: $text"
        Assert-True ($text -notmatch 'TOKEN_NAO_EXIBIR|VERIFICADOR_NAO_EXIBIR') 'Monitor vazou segredo.'
    }

    Invoke-Test 'Agent Skill has valid local structure and safety rules' {
        $skillRoot = Join-Path $repoRoot '.agents\skills\cloudcartridge'
        $skillPath = Join-Path $skillRoot 'SKILL.md'
        $skillText = Get-Content -LiteralPath $skillPath -Raw -Encoding UTF8
        Assert-True ($skillText -match '(?s)^---\s*\r?\nname: cloud-cartridge\r?\ndescription: .+?\r?\n---') 'Frontmatter da Skill invalido.'
        Assert-True ($skillText -match 'Never print' -and $skillText -match 'Never expose the Host' -and $skillText -match 'fixture') 'Skill perdeu limites de seguranca/validacao.'
        Assert-True (Test-Path -LiteralPath (Join-Path $skillRoot 'references\commands.md') -PathType Leaf) 'Referencia de comandos ausente.'
        Assert-True (Test-Path -LiteralPath (Join-Path $skillRoot 'references\troubleshooting.md') -PathType Leaf) 'Referencia de troubleshooting ausente.'
    }

    Invoke-Test 'Release package excludes runtime and secret data' {
        $packagePath = Join-Path $tempRoot 'package\CloudCartridge-test.zip'
        $previewOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'Criar_Pacote.ps1') -OutputPath $packagePath 2>&1
        $preview = ($previewOutput -join "`n") | ConvertFrom-Json
        Assert-True ($LASTEXITCODE -eq 0 -and $preview.dry_run -and -not (Test-Path -LiteralPath $packagePath)) 'Preview do pacote gravou arquivo.'
        $packageOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'Criar_Pacote.ps1') -OutputPath $packagePath -Apply 2>&1
        Assert-True ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $packagePath -PathType Leaf)) "Empacotamento falhou: $($packageOutput -join ' ')"
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $archive = [IO.Compression.ZipFile]::OpenRead($packagePath)
        try {
            $names = @($archive.Entries | ForEach-Object FullName)
            Assert-True ($names -contains 'README.md' -and $names -contains 'MANIFEST-SHA256.txt') 'Pacote sem README ou manifesto.'
            $forbidden = @($names | Where-Object { $_ -match '(^|/)(\.tmp|config\.json|host-data|backups|dist|client-credentials)' -or $_ -match '\.(log|tmp|bak|zip)$' })
            Assert-True ($forbidden.Count -eq 0) "Pacote contem dados proibidos: $($forbidden -join ', ')"
        } finally { $archive.Dispose() }
    }

    Invoke-Test 'Publish script has no force push' {
        $publishText = Get-Content -LiteralPath (Join-Path $repoRoot 'Publicar_no_GitHub.cmd') -Raw
        Assert-True ($publishText -notmatch 'push[^\r\n]*--force') 'Force push ainda presente.'
    }

    Invoke-Test 'Context menu does not promise unsupported Google Drive eviction' {
        $contextText = Get-Content -LiteralPath (Join-Path $repoRoot 'setup_context_menu.ps1') -Raw -Encoding UTF8
        Assert-True ($contextText -notmatch 'attrib\.exe\s+\+u\s+-p') 'Menu ainda executa desidratacao nao comprovada no Google Drive.'
        Assert-True ($contextText -match 'CloudROM_Free' -and $contextText -match 'Remove-Item') 'Menu legado de liberacao nao e removido.'
    }

    Invoke-Test 'Watcher resolves scripts from its own directory' {
        $watcherText = Get-Content -LiteralPath (Join-Path $repoRoot 'CloudROM_Watcher.ps1') -Raw -Encoding UTF8
        Assert-True ($watcherText -match '\$PSScriptRoot') 'Watcher nao usa PSScriptRoot.'
        Assert-True ($watcherText -notmatch '_Arthur_Projetos') 'Watcher ainda aponta para a copia antiga.'
    }

    Invoke-Test 'Feature flags are enforced by runtime scripts' {
        $launcherText = Get-Content -LiteralPath (Join-Path $repoRoot 'CloudROM_Launcher.ps1') -Raw -Encoding UTF8
        $telemetryText = Get-Content -LiteralPath (Join-Path $repoRoot 'CloudROM_Telemetry.ps1') -Raw -Encoding UTF8
        Assert-True ($launcherText -match 'enable_cloud_save_sync') 'Launcher ignora flag de save sync.'
        Assert-True ($telemetryText -match 'enable_cloud_save_sync') 'Telemetria ignora flag de save sync.'
        Assert-True ($telemetryText -match 'enable_multi_disc_prefetch') 'Telemetria ignora flag multidisco.'
        Assert-True ($launcherText -match 'cleanup_enabled') 'Launcher ignora flag de limpeza.'
    }

    Invoke-Test 'Launcher and telemetry smoke use isolated fixtures' {
        $fixtureRoot = Join-Path $tempRoot 'runtime-fixture'
        $fixtureLibrary = Join-Path $fixtureRoot 'library'
        $fixtureSystem = Join-Path $fixtureLibrary 'Test System'
        New-Item -ItemType Directory -Path $fixtureSystem -Force | Out-Null
        foreach ($name in @('CloudCartridge.Core.psm1', 'CloudROM_Launcher.ps1', 'CloudROM_Telemetry.ps1')) {
            Copy-Item -LiteralPath (Join-Path $repoRoot $name) -Destination $fixtureRoot
        }
        $fixtureConfig = [PSCustomObject]@{
            google_drive_roms_path     = ''
            local_roms_path            = $fixtureLibrary
            retroarch_path             = (Join-Path $fixtureRoot 'missing-retroarch.exe')
            retention_days             = 3
            cleanup_enabled            = $true
            enable_cloud_save_sync     = $false
            enable_multi_disc_prefetch = $false
            enable_telemetry_hud       = $false
            max_concurrent_downloads   = 3
        }
        Write-CloudCartridgeJsonAtomic -InputObject $fixtureConfig -Path (Join-Path $fixtureRoot 'config.json')

        $previousPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $launcherOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $fixtureRoot 'CloudROM_Launcher.ps1') -PurgeOnly 2>&1
        $launcherExitCode = $LASTEXITCODE
        $ErrorActionPreference = $previousPreference
        Assert-True ($launcherExitCode -eq 0) "Smoke do Launcher falhou: $($launcherOutput -join ' ')"

        $fakeGame = Join-Path $fixtureSystem 'Fixture Game.chd'
        [System.IO.File]::WriteAllBytes($fakeGame, [byte[]](1, 2, 3, 4, 5, 6, 7, 8))
        $ErrorActionPreference = 'Continue'
        $telemetryOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $fixtureRoot 'CloudROM_Telemetry.ps1') -FilePath $fakeGame -PrefetchOnly 2>&1
        $telemetryExitCode = $LASTEXITCODE
        $ErrorActionPreference = $previousPreference
        Assert-True ($telemetryExitCode -eq 0) "Smoke da Telemetria falhou: $($telemetryOutput -join ' ')"

        $registryPath = Join-Path $fixtureLibrary '.cache_registry.json'
        Assert-True (Test-Path -LiteralPath $registryPath -PathType Leaf) 'Telemetria nao criou registro isolado.'
        $registry = Get-Content -LiteralPath $registryPath -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert-True (@($registry.games.PSObject.Properties).Count -eq 1) 'Registro isolado nao recebeu o jogo ficticio.'
        $expectedHash = (Get-FileHash -LiteralPath $fakeGame -Algorithm SHA256).Hash.ToLowerInvariant()
        Assert-True ($registry.games.$fakeGame.sha256 -eq $expectedHash) 'Registro isolado nao persistiu o SHA-256.'
        $downloadJournal = Get-Content -LiteralPath (Join-Path $fixtureLibrary '.download_jobs.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert-True ($downloadJournal.jobs[0].state -eq 'completed') 'Job isolado nao terminou como concluido.'
        Assert-True ($downloadJournal.jobs[0].content_sha256 -eq $expectedHash) 'Journal isolado nao persistiu o SHA-256.'
    }

    Invoke-Test 'Telemetry download HUD uses dynamic anchors and prevents line wrapping' {
        $telemetrySource = Get-Content -LiteralPath (Join-Path $repoRoot 'CloudROM_Telemetry.ps1') -Raw -Encoding UTF8
        Assert-True ($telemetrySource -notmatch 'Set-TelemetryCursor\s+-left\s+0\s+-top\s+(9|10|11|12|13)\b') 'Telemetria ainda usa linhas fixas de cursor.'
        Assert-True ($telemetrySource -match '\$progressAnchorTop' -and $telemetrySource -match '\$footerAnchorTop') 'Telemetria nao usa ancoras dinamicas de cursor.'

        $uiRoot = Join-Path $tempRoot 'telemetry-ui-fixture'
        $uiLibrary = Join-Path $uiRoot 'library'
        $uiSystem = Join-Path $uiLibrary 'Sony - PlayStation'
        New-Item -ItemType Directory -Path $uiSystem -Force | Out-Null
        foreach ($name in @('CloudCartridge.Core.psm1', 'CloudROM_Telemetry.ps1')) {
            Copy-Item -LiteralPath (Join-Path $repoRoot $name) -Destination $uiRoot
        }
        $uiConfig = [PSCustomObject]@{
            google_drive_roms_path     = ''
            local_roms_path            = $uiLibrary
            retroarch_path             = (Join-Path $uiRoot 'missing-retroarch.exe')
            retention_days             = 3
            cleanup_enabled            = $true
            enable_cloud_save_sync     = $false
            enable_multi_disc_prefetch = $false
            enable_telemetry_hud       = $true
            max_concurrent_downloads   = 3
        }
        Write-CloudCartridgeJsonAtomic -InputObject $uiConfig -Path (Join-Path $uiRoot 'config.json')

        $longGameName = 'Final Fantasy VII - International Collector Ultimate Edition Extended Director Cut (USA, Europe) (Rev 2) (Disc 1).chd'
        $longGamePath = Join-Path $uiSystem $longGameName
        [System.IO.File]::WriteAllBytes($longGamePath, [byte[]](10, 20, 30, 40, 50, 60, 70, 80))

        $previousPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $uiOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $uiRoot 'CloudROM_Telemetry.ps1') -FilePath $longGamePath -NoWaitAfter -AlwaysOnTop -Ascii -NoColor 2>&1
        $uiExitCode = $LASTEXITCODE
        $popoutOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $uiRoot 'CloudROM_Telemetry.ps1') -FilePath $longGamePath -NoWaitAfter -AlwaysOnTop -Popout -Ascii -NoColor 2>&1
        $popoutExitCode = $LASTEXITCODE
        $ErrorActionPreference = $previousPreference
        Assert-True ($uiExitCode -eq 0) "Renderizacao da Telemetria falhou: $($uiOutput -join ' ')"
        Assert-True ($popoutExitCode -eq 0) "Renderizacao do Popout falhou: $($popoutOutput -join ' ')"

        $boxLines = @($uiOutput | ForEach-Object { [string]$_ } | Where-Object { $_ -match '^(\+|\|)' })
        Assert-True ($boxLines.Count -ge 10) "Card da barra de download nao foi renderizado corretamente ($($boxLines.Count) linhas)."
        foreach ($line in $boxLines) {
            Assert-True ($line.Length -eq 88) "Linha do card desalinhada (largura $($line.Length) != 88): $line"
        }

        $popoutLines = @($popoutOutput | ForEach-Object { [string]$_ } | Where-Object { $_ -match '^(\+|\|)' })
        Assert-True ($popoutLines.Count -eq 8) "Card popout wireframe deveria ter 8 linhas (obtido: $($popoutLines.Count))."
        foreach ($line in $popoutLines) {
            Assert-True ($line.Length -eq 64) "Linha do popout desalinhada (largura $($line.Length) != 64): $line"
        }

        $launcherSource = Get-Content -LiteralPath (Join-Path $repoRoot 'CloudROM_Launcher.ps1') -Raw -Encoding UTF8
        $watcherSource = Get-Content -LiteralPath (Join-Path $repoRoot 'CloudROM_Watcher.ps1') -Raw -Encoding UTF8
        Assert-True ($launcherSource -match '-NoWaitAfter' -and $launcherSource -match '-AlwaysOnTop' -and $launcherSource -match '-Popout') 'Launcher nao usa fluxo baixar-primeiro com popout.'
        Assert-True ($launcherSource -notmatch '-LaunchAfter:\$false') 'Launcher passa -LaunchAfter:$false invalido para powershell.exe -File.'
        Assert-True ($watcherSource -match '-AlwaysOnTop' -and $watcherSource -match '-Popout') 'Watcher nao ativa modo popout na telemetria.'
        Assert-True ($watcherSource -notmatch '-LaunchAfter:') 'Watcher passa -LaunchAfter:$false invalido para powershell.exe -File.'
        Assert-True ($watcherSource -match 'System\.Threading\.Mutex') 'Watcher nao usa Mutex de instancia unica.'
        Assert-True ($watcherSource -notmatch 'Register-ObjectEvent') 'Watcher ainda usa Register-ObjectEvent com escopo isolado.'
    }

    Invoke-Test 'Watcher background mode runs cleanly in isolated fixture and setup previews safely' {
        $watchRoot = Join-Path $tempRoot 'watcher-bg-fixture'
        $watchLib = Join-Path $watchRoot 'library'
        $watchRaDir = Join-Path $watchRoot 'retroarch'
        $watchHistoryDir = Join-Path $watchRaDir 'playlists\builtin'
        New-Item -ItemType Directory -Path $watchLib, $watchHistoryDir -Force | Out-Null
        foreach ($name in @('CloudCartridge.Core.psm1', 'CloudROM_Watcher.ps1', 'Setup_Background_Watcher.ps1')) {
            Copy-Item -LiteralPath (Join-Path $repoRoot $name) -Destination $watchRoot
        }
        [System.IO.File]::WriteAllText((Join-Path $watchRaDir 'retroarch.cfg'), 'content_history_path = ":\playlists\builtin\content_history.lpl"', [System.Text.Encoding]::UTF8)
        [System.IO.File]::WriteAllText((Join-Path $watchHistoryDir 'content_history.lpl'), '{"version":"1.5","items":[]}', [System.Text.Encoding]::UTF8)

        $watchConfig = [PSCustomObject]@{
            google_drive_roms_path     = ''
            local_roms_path            = $watchLib
            retroarch_path             = (Join-Path $watchRaDir 'retroarch.exe')
            retention_days             = 3
            cleanup_enabled            = $true
            enable_cloud_save_sync     = $false
            enable_multi_disc_prefetch = $false
            enable_telemetry_hud       = $true
            max_concurrent_downloads   = 3
        }
        $watchConfigPath = Join-Path $watchRoot 'config.json'
        $watchLogPath = Join-Path $watchRoot 'watcher.log'
        Write-CloudCartridgeJsonAtomic -InputObject $watchConfig -Path $watchConfigPath

        $previousPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $watchOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $watchRoot 'CloudROM_Watcher.ps1') -Hidden -Once -LogPath $watchLogPath 2>&1
        $watchExit = $LASTEXITCODE
        $dryOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $watchRoot 'Setup_Background_Watcher.ps1') -DryRun -TaskName 'CloudCartridge-Test-DryRun' 2>&1
        $dryExit = $LASTEXITCODE
        $ErrorActionPreference = $previousPreference

        Assert-True ($watchExit -eq 0) "Watcher em modo oculto falhou: $($watchOut -join ' ')"
        Assert-True (Test-Path -LiteralPath $watchLogPath -PathType Leaf) 'Watcher nao gravou log estruturado.'
        $watchLogText = Get-Content -LiteralPath $watchLogPath -Raw -Encoding UTF8
        Assert-True ($watchLogText -match 'playlists\\builtin\\content_history\.lpl') 'Watcher nao resolveu content_history_path do retroarch.cfg.'
        Assert-True ($dryExit -eq 0) "DryRun do Setup_Background_Watcher falhou: $($dryOut -join ' ')"
        Assert-True ($null -eq (Get-ScheduledTask -TaskName 'CloudCartridge-Test-DryRun' -ErrorAction SilentlyContinue)) 'DryRun registrou tarefa agendada indevidamente.'
    }

    Invoke-Test 'Popout preferences validate corners and save directories avoid hardcoded paths' {
        $prefPath = Join-Path $tempRoot 'popout-prefs\config.json'
        $updated = Update-CloudCartridgeConfig -ConfigPath $prefPath -Values @{ popout_corner = 'bottom-right'; popout_close_on_complete = $true }
        Assert-True ($updated.popout_corner -eq 'bottom-right' -and $updated.popout_close_on_complete -eq $true) 'Preferencias do popout nao foram salvas.'
        $invalidCornerRejected = $false
        try { Update-CloudCartridgeConfig -ConfigPath $prefPath -Values @{ popout_corner = 'center' } -DryRun | Out-Null } catch { $invalidCornerRejected = $true }
        Assert-True $invalidCornerRejected 'popout_corner invalido foi aceito.'

        $saveRaDir = Join-Path $tempRoot 'portable-ra-saves'
        New-Item -ItemType Directory -Path $saveRaDir -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $saveRaDir 'retroarch.cfg'), "savefile_directory = `":\custom_saves`"`nsavestate_directory = `":\custom_states`"", [System.Text.Encoding]::UTF8)
        $resolvedDirs = @(Get-CloudCartridgeLocalSaveDirectories -RetroArchPath (Join-Path $saveRaDir 'retroarch.exe') -LocalRomsPath (Join-Path $tempRoot 'roms'))
        Assert-True ($resolvedDirs -contains (Join-Path $saveRaDir 'custom_saves')) 'savefile_directory do retroarch.cfg nao foi resolvido.'
        Assert-True ($resolvedDirs -contains (Join-Path $saveRaDir 'custom_states')) 'savestate_directory do retroarch.cfg nao foi resolvido.'

        $telemetrySrc = Get-Content -LiteralPath (Join-Path $repoRoot 'CloudROM_Telemetry.ps1') -Raw -Encoding UTF8
        $launcherSrc = Get-Content -LiteralPath (Join-Path $repoRoot 'CloudROM_Launcher.ps1') -Raw -Encoding UTF8
        $abrirCmd = Get-Content -LiteralPath (Join-Path $repoRoot 'Abrir_RetroArch_com_Telemetria.cmd') -Raw -Encoding UTF8
        Assert-True ($telemetrySrc -notmatch 'C:\\RetroArch-Win64\\saves') 'Telemetria ainda tem caminho fixo de saves.'
        Assert-True ($launcherSrc -notmatch 'C:\\RetroArch-Win64\\saves') 'Launcher ainda tem caminho fixo de saves.'
        Assert-True ($abrirCmd -notmatch 'Stop-Process') 'Abrir_RetroArch_com_Telemetria.cmd ainda encerra o Watcher em segundo plano.'
    }

    Invoke-Test 'System tray icon is valid ICO and tray menu exposes required shortcuts' {
        $icoFile = Join-Path $repoRoot 'assets\cloudcartridge-tray.ico'
        Assert-True (Test-Path -LiteralPath $icoFile -PathType Leaf) 'Icone da bandeja nao encontrado.'
        $headerBytes = [System.IO.File]::ReadAllBytes($icoFile)
        Assert-True ($headerBytes.Length -gt 64 -and $headerBytes[0] -eq 0 -and $headerBytes[1] -eq 0 -and $headerBytes[2] -eq 1 -and $headerBytes[3] -eq 0) 'Cabecalho ICO invalido.'

        $traySrc = Get-Content -LiteralPath (Join-Path $repoRoot 'CloudCartridge.Tray.ps1') -Raw -Encoding UTF8
        Assert-True ($traySrc -match 'System\.Threading\.Mutex') 'Tray nao usa Mutex de instancia unica.'
        Assert-True ($traySrc -match 'MouseButtons\]::Left') 'Tray nao abre menu com botao esquerdo.'

        $previousPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $menuJson = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'CloudCartridge.Tray.ps1') -ListMenu 2>&1
        $menuExit = $LASTEXITCODE
        $ErrorActionPreference = $previousPreference
        Assert-True ($menuExit -eq 0) "ListMenu do Tray falhou: $($menuJson -join ' ')"
        $menuItems = @((($menuJson -join "`n") | ConvertFrom-Json))
        $menuIds = @($menuItems | ForEach-Object { $_.Id })
        foreach ($reqId in @('telemetry', 'purge', 'retention_policy', 'saves', 'saves_dir', 'detect_emulators', 'manual_emulator', 'playlists_preview', 'thumbs_preview', 'popout_corner', 'popout_complete', 'doctor', 'host_monitor', 'exit')) {
            Assert-True ($menuIds -contains $reqId) "Atalho obrigatorio ausente na bandeja: $reqId"
        }

        $telemetrySrc2 = Get-Content -LiteralPath (Join-Path $repoRoot 'CloudROM_Telemetry.ps1') -Raw -Encoding UTF8
        $launcherSrc2 = Get-Content -LiteralPath (Join-Path $repoRoot 'CloudROM_Launcher.ps1') -Raw -Encoding UTF8
        Assert-True ($telemetrySrc2 -match 'Invoke-CloudCartridgeSaveReconcileGuarded') 'Telemetria nao usa SaveGuardian 3-vias.'
        Assert-True ($launcherSrc2 -match 'Invoke-CloudCartridgeSaveReconcileGuarded') 'Launcher nao usa SaveGuardian 3-vias.'

        $qrOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'Gerar_QR_Doacao.ps1') -Payload 'https://example.org/donate' 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "DryRun do Gerar_QR_Doacao falhou: $($qrOut -join ' ')"
        $qrPlan = ($qrOut -join "`n") | ConvertFrom-Json
        Assert-True ($qrPlan.dry_run -eq $true -and $qrPlan.applied -eq $false) 'Gerar_QR_Doacao sem -Apply nao ficou em modo previa.'

        $trayFixture = Join-Path $tempRoot 'tray-saves'
        $localLibrary = Join-Path $trayFixture 'local'
        $cloudLibrary = Join-Path $trayFixture 'cloud'
        $localSaves = Join-Path $localLibrary '_RA_SAVES'
        New-Item -ItemType Directory -Path $localSaves, (Join-Path $cloudLibrary '_RA_SAVES') -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $localSaves 'Fixture.srm'), 'fixture')
        $trayConfig = Join-Path $trayFixture 'config.json'
        Write-CloudCartridgeJsonAtomic -InputObject @{
            local_roms_path = $localLibrary
            google_drive_roms_path = $cloudLibrary
            retroarch_path = ''
        } -Path $trayConfig

        $viewPowerShell = (Get-Process -Id $PID).Path
        $viewScript = Join-Path $repoRoot 'CloudCartridge.TrayViews.ps1'
        $viewOut = & $viewPowerShell -NoProfile -ExecutionPolicy Bypass -File $viewScript -View saves -ConfigPath $trayConfig -NoPause -Ascii -NoColor 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "TrayViews (saves) falhou: $($viewOut -join ' ')"
        Assert-True (($viewOut -join ' ') -match 'Total encontrado localmente: 1 arquivo') 'TrayViews nao contou o save da fixture.'
        Assert-True (($viewOut -join ' ') -match '\[OK\] Conectado') 'TrayViews nao detectou a pasta de backup da fixture.'

        $mountedDrives = @((Get-PSDrive -PSProvider FileSystem).Name)
        $missingDrive = 90..68 | ForEach-Object { [string][char]$_ } |
            Where-Object { $mountedDrives -notcontains $_ } | Select-Object -First 1
        Assert-True (-not [string]::IsNullOrWhiteSpace($missingDrive)) 'Nenhuma letra de unidade disponivel para o teste offline.'
        $offlineRoot = '{0}:\CloudCartridge-Tray-Fixture' -f $missingDrive
        Write-CloudCartridgeJsonAtomic -InputObject @{
            local_roms_path = "$offlineRoot\local"
            google_drive_roms_path = "$offlineRoot\cloud"
            retroarch_path = "$offlineRoot\retroarch.exe"
        } -Path $trayConfig
        $offlineViewOut = & $viewPowerShell -NoProfile -ExecutionPolicy Bypass -File $viewScript -View saves -ConfigPath $trayConfig -NoPause -Ascii -NoColor 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "TrayViews (saves) falhou com unidade ausente: $($offlineViewOut -join ' ')"
        Assert-True (($offlineViewOut -join ' ') -match 'Total encontrado localmente: 0 arquivo') 'TrayViews nao exibiu o total com a unidade offline.'
        Assert-True (($offlineViewOut -join ' ') -match 'Pasta _RA_SAVES na nuvem nao localizada') 'TrayViews nao avisou que o backup esta indisponivel.'
        $viewBoxLines = @($viewOut | ForEach-Object { [string]$_ } | Where-Object { $_ -match '^(\+|\|)' })
        Assert-True ($viewBoxLines.Count -ge 6) 'TrayViews nao renderizou card wireframe.'
        foreach ($vl in $viewBoxLines) {
            Assert-True ($vl.Length -eq 84) "Linha do TrayViews desalinhada ($($vl.Length) != 84): $vl"
        }
    }

    Invoke-Test 'Global i18n locales have full key parity and valid language selection' {
        $localesDir = Join-Path $repoRoot 'locales'
        $expectedLangs = @('pt-BR', 'en-US', 'es-ES', 'fr-FR', 'ja-JP', 'zh-CN')
        $baseObj = [System.IO.File]::ReadAllText((Join-Path $localesDir 'pt-BR.json'), [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $baseKeys = @($baseObj.PSObject.Properties.Name | Sort-Object)
        Assert-True ($baseKeys.Count -ge 40) 'pt-BR.json possui poucas chaves de traducao.'

        foreach ($lang in $expectedLangs) {
            $lPath = Join-Path $localesDir "$lang.json"
            Assert-True (Test-Path -LiteralPath $lPath -PathType Leaf) "Arquivo de idioma ausente: $lang.json"
            $lObj = [System.IO.File]::ReadAllText($lPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            $lKeys = @($lObj.PSObject.Properties.Name | Sort-Object)
            Assert-True (($lKeys -join ',') -eq ($baseKeys -join ',')) "Chaves divergentes em $lang.json."
        }

        $langCfgPath = Join-Path $tempRoot 'i18n\config.json'
        $savedJa = Update-CloudCartridgeConfig -ConfigPath $langCfgPath -Values @{ language = 'ja-JP' }
        Assert-True ($savedJa.language -eq 'ja-JP') 'Idioma ja-JP nao foi salvo.'
        $badLangRejected = $false
        try { Update-CloudCartridgeConfig -ConfigPath $langCfgPath -Values @{ language = 'xx-XX' } -DryRun | Out-Null } catch { $badLangRejected = $true }
        Assert-True $badLangRejected 'Idioma invalido xx-XX foi aceito.'

        $enLocale = Get-CloudCartridgeLocale -Language 'en-US' -LocalesRoot $localesDir
        Assert-True ((Get-CloudCartridgeText -Locale $enLocale -Key 'view_status_ok') -eq '[OK] ALL READY TO PLAY') 'Traducao en-US incorreta.'
        $enViewOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'CloudCartridge.TrayViews.ps1') -View doctor -Language en-US -NoPause -Ascii -NoColor 2>&1
        Assert-True ($LASTEXITCODE -eq 0 -and (($enViewOut -join "`n") -match 'SYSTEM DIAGNOSTICS')) 'TrayViews em en-US nao aplicou traducao.'
    }

    Invoke-Test 'Beta Login isolates per-user save folder with DPAPI credential' {
        $betaRoot = Join-Path $tempRoot 'beta-login'
        $betaSaves = Join-Path $betaRoot '_RA_SAVES'
        New-Item -ItemType Directory -Path $betaSaves -Force | Out-Null
        $betaDb = Join-Path $betaSaves '_beta_profiles.json'
        $betaCred = Join-Path $betaRoot 'active-profile.dpapi.json'

        $unauth = Get-CloudCartridgeActiveProfileSaveRoot -BaseSavesRoot $betaSaves -CredentialPath $betaCred -DatabasePath $betaDb
        Assert-True (-not $unauth.authenticated -and $unauth.save_root -eq $betaSaves) 'Sem login deveria manter raiz padrao.'

        $prof = New-CloudCartridgeHostProfile -DatabasePath $betaDb -DataRoot $betaSaves -DisplayName 'BetaTester'
        $null = Save-CloudCartridgeClientCredential `
            -CredentialPath $betaCred `
            -ProfileId $prof.profile_id `
            -ProfileCode $prof.profile_code `
            -DeviceToken $prof.device_token `
            -RecoveryKey $prof.recovery_key
        $auth = Get-CloudCartridgeActiveProfileSaveRoot -BaseSavesRoot $betaSaves -CredentialPath $betaCred -DatabasePath $betaDb
        Assert-True ($auth.authenticated -and $auth.profile_id -eq $prof.profile_id -and $auth.display_name -eq 'BetaTester') 'Perfil autenticado nao foi resolvido.'
        $expectedUserRoot = Join-Path (Join-Path $betaSaves 'profiles') $prof.profile_id
        Assert-True ($auth.save_root -eq $expectedUserRoot) 'Pasta isolada de saves do perfil incorreta.'
    }

    Invoke-Test 'Support channels config, FUNDING.yml and Tray support view work cleanly' {
        $supportPath = Join-Path $repoRoot 'support.json'
        $fundingPath = Join-Path $repoRoot '.github\FUNDING.yml'
        $apoiePath = Join-Path $repoRoot 'docs\APOIE.md'
        Assert-True (Test-Path -LiteralPath $supportPath -PathType Leaf) 'support.json ausente.'
        Assert-True (Test-Path -LiteralPath $fundingPath -PathType Leaf) '.github/FUNDING.yml ausente.'
        Assert-True (Test-Path -LiteralPath $apoiePath -PathType Leaf) 'docs/APOIE.md ausente.'
        $sup = Get-Content -LiteralPath $supportPath -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert-True ($sup.schema_version -eq 1 -and $null -ne $sup.channels.pix -and $null -ne $sup.channels.kofi -and $null -ne $sup.channels.buy_me_a_coffee -and $null -ne $sup.channels.github_sponsors) 'Schema de support.json incompleto.'
        $supOutPt = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'CloudCartridge.TrayViews.ps1') -View support -Language pt-BR -NoPause -Ascii -NoColor 2>&1
        Assert-True ($LASTEXITCODE -eq 0 -and (($supOutPt -join "`n") -match 'APOIAR O PROJETO')) 'TrayViews -View support (pt-BR) falhou.'
        $supOutEn = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'CloudCartridge.TrayViews.ps1') -View support -Language en-US -NoPause -Ascii -NoColor 2>&1
        Assert-True ($LASTEXITCODE -eq 0 -and (($supOutEn -join "`n") -match 'SUPPORT THE PROJECT')) 'TrayViews -View support (en-US) falhou.'
    }

    Invoke-Test 'CLI doctor emits versioned JSON' {
        $doctorRoot = Join-Path $tempRoot 'doctor-missing-drive'
        New-Item -ItemType Directory -Path $doctorRoot -Force | Out-Null
        $doctorFiles = @(
            'CloudCartridge.ps1',
            'CloudCartridge.Core.psm1',
            'CloudCartridge.SaveGuardian.psm1',
            'CloudCartridge.Playlists.psm1',
            'CloudCartridge.Host.psm1',
            'CloudCartridge.Mister.psm1',
            'core_mapping.json',
            'standalone_emulators.template.json'
        )
        foreach ($doctorFile in $doctorFiles) {
            Copy-Item -LiteralPath (Join-Path $repoRoot $doctorFile) -Destination $doctorRoot
        }
        $missingDriveLetter = @('Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y') | Where-Object { -not (Test-Path -LiteralPath ("${_}:\")) } | Select-Object -First 1
        Assert-True (-not [string]::IsNullOrWhiteSpace($missingDriveLetter)) 'Nao foi encontrada uma letra de unidade ausente para o teste do doctor.'
        $missingDriveRoot = "${missingDriveLetter}:\CloudCartridge-Missing-Drive"
        $doctorConfig = Get-Content -LiteralPath (Join-Path $repoRoot 'config.template.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $doctorConfig.local_roms_path = $missingDriveRoot
        $doctorConfig.google_drive_roms_path = $missingDriveRoot
        $doctorConfig.retroarch_path = [System.IO.Path]::Combine($missingDriveRoot, 'retroarch.exe')
        [System.IO.File]::WriteAllText((Join-Path $doctorRoot 'config.json'), ($doctorConfig | ConvertTo-Json -Depth 8), [System.Text.Encoding]::UTF8)

        $previousPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $doctorOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $doctorRoot 'CloudCartridge.ps1') doctor --json 2>&1
        $doctorExitCode = $LASTEXITCODE
        $ErrorActionPreference = $previousPreference
        Assert-True ($doctorExitCode -eq 0) "Doctor falhou: $($doctorOutput -join ' ')"
        $doctor = ($doctorOutput -join "`n") | ConvertFrom-Json
        Assert-True ($doctor.schema_version -eq 1) 'Schema JSON do doctor incorreto.'
        Assert-True (-not $doctor.library.exists -and $doctor.issues -contains 'library_root_missing') 'Doctor nao reportou unidade ausente de forma controlada.'
        Assert-True ($doctor.retroarch.state -in @('detected', 'not_installed')) 'Estado do RetroArch invalido.'
    }
} finally {
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "`nRESULT passed=$script:passed failed=$script:failed"
if ($script:failed -gt 0) { exit 1 }
exit 0
