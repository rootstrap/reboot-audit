BeforeAll {
    $script:FunctionPath = Join-Path -Path $PSScriptRoot -ChildPath '../src/RebootAudit/Public/Get-RebootRemediation.ps1'
    $manifestPath = Join-Path -Path $PSScriptRoot -ChildPath '../src/RebootAudit/RebootAudit.psd1'
    Get-Module -Name RebootAudit | Remove-Module -Force
    Import-Module -Name $manifestPath -Force
}

AfterAll {
    Get-Module -Name RebootAudit | Remove-Module -Force
}

Describe 'Get-RebootRemediation' {
    Context 'text output' {
        BeforeAll {
            $script:Text = Get-RebootRemediation
        }

        It 'returns one block of text by default' {
            $script:Text | Should -BeOfType [string]
            @($script:Text).Count | Should -Be 1
            $script:Text | Should -Match 'has not changed anything'
        }

        It 'contains the GPO path and value' {
            $script:Text | Should -Match ([regex]::Escape('Computer Configuration > Administrative Templates > System > Shutdown > Require use of fast startup'))
            $script:Text | Should -Match 'Value:\s+Disabled'
        }

        It 'contains the powercfg /h off notes, Intune, registry and scheduled restart guidance' {
            $script:Text | Should -Match 'powercfg /h off'
            $script:Text | Should -Match 'hiberfil\.sys'
            $script:Text | Should -Match 'Settings catalog'
            $script:Text | Should -Match 'Detection script'
            $script:Text | Should -Match ([regex]::Escape('HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Power\HiberbootEnabled'))
            $script:Text | Should -Match ([regex]::Escape('HKLM\SOFTWARE\Policies\Microsoft\Windows\System\HiberbootEnabled'))
            $script:Text | Should -Match 'Specify deadlines for automatic updates and restarts'
        }
    }

    Context 'object output' {
        It 'returns one object per topic, in order' {
            $items = @(Get-RebootRemediation -Format Object)
            $items.Count | Should -Be 5
            $items[0].PSObject.TypeNames | Should -Contain 'RebootAudit.Remediation'
            @($items.Topic) | Should -Be @('GroupPolicy', 'PowerCfg', 'Intune', 'Registry', 'ScheduledRestart')
            ($items | Where-Object Topic -eq 'Registry').Value | Should -Be '0'
        }

        It 'filters by topic' {
            $items = @(Get-RebootRemediation -Topic Intune, Registry -Format Object)
            @($items.Topic) | Should -Be @('Intune', 'Registry')
            $items[0].Sample | Should -Match 'exit 1'
            $text = Get-RebootRemediation -Topic GroupPolicy
            $text | Should -Match 'Require use of fast startup'
            $text | Should -Not -Match 'powercfg /hibernate off'
        }
    }

    Context 'read-only' {
        It 'runs no state-changing command' {
            $commands = @('Set-ItemProperty', 'New-ItemProperty', 'Remove-ItemProperty', 'New-Item', 'Set-Item', 'Restart-Computer',
                'Stop-Computer', 'Start-Process', 'Invoke-Expression', 'Invoke-CimMethod', 'Set-CimInstance', 'Invoke-Command', 'powercfg', 'reg', 'gpupdate')
            # Pester can only mock commands that exist on this OS (powercfg, reg and CIM are Windows-only).
            $commands = @($commands | Where-Object { Get-Command -Name $_ -ErrorAction SilentlyContinue })
            foreach ($command in $commands) {
                Mock -ModuleName RebootAudit -CommandName $command -MockWith { throw "Unexpected call" }
            }
            $null = Get-RebootRemediation
            $null = Get-RebootRemediation -Format Object
            foreach ($command in $commands) {
                Should -Invoke -ModuleName RebootAudit -CommandName $command -Times 0 -Exactly
            }
        }

        It 'only calls harmless commands; every sample is a string literal' {
            $tokens = $null
            $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path -Path $script:FunctionPath).Path, [ref]$tokens, [ref]$errors)
            $errors | Should -BeNullOrEmpty
            $called = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true) |
                    ForEach-Object { $_.GetCommandName() } | Sort-Object -Unique)
            $allowed = @('New-Object', 'Where-Object')
            foreach ($name in $called) { $allowed | Should -Contain $name }
            $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true) |
                ForEach-Object { $_.Member.Value } | Sort-Object -Unique | ForEach-Object { $_ | Should -BeIn @('Add', 'ToArray', 'Trim') }
        }
    }
}
