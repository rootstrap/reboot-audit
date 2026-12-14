BeforeAll {
    $script:RepoRoot = (Resolve-Path -Path (Join-Path -Path $PSScriptRoot -ChildPath '..')).Path
    $script:ManifestPath = Join-Path -Path $script:RepoRoot -ChildPath 'src/RebootAudit/RebootAudit.psd1'
    Get-Module -Name RebootAudit | Remove-Module -Force
    Import-Module -Name $script:ManifestPath -Force
}

AfterAll {
    Get-Module -Name RebootAudit | Remove-Module -Force
}

Describe 'README' {
    BeforeAll {
        $script:ReadmeLines = @(Get-Content -LiteralPath (Join-Path -Path $script:RepoRoot -ChildPath 'README.md') -Encoding UTF8)
    }

    It 'keeps the title and the attribution line right under it' {
        $script:ReadmeLines[0] | Should -BeExactly '# reboot-audit'
        $text = @($script:ReadmeLines | Select-Object -Skip 1 | Where-Object { $_.Trim() }) | Select-Object -First 1
        $text | Should -BeExactly 'Created using [Rootshift](https://rootshift.ai), by [Rootstrap](https://www.rootstrap.com).'
    }

    It 'links the sample report, the examples and the inspiring thread' {
        $readme = $script:ReadmeLines -join "`n"
        $readme | Should -Match ([regex]::Escape('docs/sample-report.html'))
        $readme | Should -Match ([regex]::Escape('examples/thresholds.json'))
        $readme | Should -Match ([regex]::Escape('https://www.reddit.com/r/sysadmin/comments/1ykavdk/'))
    }

    It 'uses only existing parameters of RebootAudit commands in its examples' {
        $readme = $script:ReadmeLines -join "`n"
        $blocks = [regex]::Matches($readme, '(?s)```powershell\n(.*?)```') | ForEach-Object { $_.Groups[1].Value }
        $commands = @(Get-Command -Module RebootAudit)
        $checked = 0
        foreach ($block in $blocks) {
            $tokens = $null
            $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseInput($block, [ref]$tokens, [ref]$errors)
            foreach ($call in $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true)) {
                $command = $commands | Where-Object { $_.Name -eq $call.GetCommandName() }
                if (-not $command) { continue }
                foreach ($parameter in $call.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] }) {
                    "$($command.Name) -$($parameter.ParameterName)" | Should -BeIn @($command.Parameters.Keys | ForEach-Object { "$($command.Name) -$_" })
                    $checked++
                }
            }
        }
        $checked | Should -BeGreaterThan 10
    }
}

Describe 'Examples' {
    It 'loads <_> as a threshold config' -ForEach @('thresholds.json', 'thresholds.psd1') {
        $path = Join-Path -Path $script:RepoRoot -ChildPath "examples/$_"
        $threshold = InModuleScope RebootAudit -Parameters @{ ConfigPath = $path } {
            param($ConfigPath)
            Resolve-RebootAuditThreshold -ConfigPath $ConfigPath
        }
        $threshold.PendingRebootDays | Should -Be 7
        $threshold.NoRealRestartDays | Should -Be 21
    }

    It 'reads the example computer list' {
        $targets = @(Get-RebootAuditTarget -Path (Join-Path -Path $script:RepoRoot -ChildPath 'examples/computers.txt'))
        @($targets.ComputerName) | Should -Be @('WS-ACCT-01', 'WS-ACCT-02', 'WS-SALES-07')
    }
}

Describe 'Sample report' {
    It 'is committed, self-contained and built from the mocked contoso hosts' {
        $html = Get-Content -LiteralPath (Join-Path -Path $script:RepoRoot -ChildPath 'docs/sample-report.html') -Raw -Encoding UTF8
        $html | Should -Match 'WS-SALES-07\.contoso\.com'
        $html | Should -Match 'sev-high'
        $html | Should -Not -Match '(src|href)="https?:'
    }

    It 'can be regenerated from mocked data' {
        $path = Join-Path -Path $TestDrive -ChildPath 'sample.html'
        $null = & (Join-Path -Path $script:RepoRoot -ChildPath 'tools/New-RebootAuditSampleReport.ps1') -Path $path
        $html = Get-Content -LiteralPath $path -Raw
        $html | Should -Match 'id="card-faststartup"'
        $html | Should -Match 'WS-KIOSK-05\.contoso\.com'
        ([regex]::Matches($html, '<details id="host-')).Count | Should -Be 8
    }
}

Describe 'Package' {
    BeforeAll {
        $script:Out = Join-Path -Path $TestDrive -ChildPath 'out'
        $script:Zip = & (Join-Path -Path $script:RepoRoot -ChildPath 'build.ps1') -Task Package -OutputPath $script:Out
        $script:Version = (Import-PowerShellDataFile -Path $script:ManifestPath).ModuleVersion
    }

    It 'writes RebootAudit-<version>.zip and its SHA256 file' {
        Split-Path -Path $script:Zip -Leaf | Should -Be "RebootAudit-$($script:Version).zip"
        Test-Path -LiteralPath $script:Zip -PathType Leaf | Should -BeTrue
        $line = Get-Content -LiteralPath "$($script:Zip).sha256"
        $hash = (Get-FileHash -LiteralPath $script:Zip -Algorithm SHA256).Hash.ToLowerInvariant()
        $line | Should -Be "$hash  RebootAudit-$($script:Version).zip"
    }

    It 'holds a RebootAudit module folder that imports' {
        $expanded = Join-Path -Path $TestDrive -ChildPath 'expanded'
        Expand-Archive -LiteralPath $script:Zip -DestinationPath $expanded
        $manifest = Join-Path -Path $expanded -ChildPath 'RebootAudit/RebootAudit.psd1'
        (Test-ModuleManifest -Path $manifest -ErrorAction Stop).Version | Should -Be ([version]$script:Version)
        foreach ($file in @('RebootAudit.psm1', 'LICENSE', 'README.md', 'CHANGELOG.md', 'Public/Invoke-RebootAudit.ps1', 'Private/Get-RebootAuditCimInstance.ps1')) {
            Test-Path -LiteralPath (Join-Path -Path $expanded -ChildPath "RebootAudit/$file") -PathType Leaf | Should -BeTrue
        }
        Test-Path -LiteralPath (Join-Path -Path $expanded -ChildPath 'RebootAudit/tests') | Should -BeFalse

        # A separate process, so the packaged copy does not clash with the module loaded from src.
        $job = Start-Job -ScriptBlock {
            Import-Module -Name $using:manifest -ErrorAction Stop
            (Get-RebootAuditInfo).Version.ToString()
        }
        $null = Wait-Job -Job $job -Timeout 120
        Receive-Job -Job $job -ErrorAction Stop | Should -Be $script:Version
        Remove-Job -Job $job -Force
    }
}
