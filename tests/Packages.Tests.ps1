BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    function winget { }
}

Describe 'Install-WinGetPackage' {
    BeforeEach {
        Reset-TestState
        $context = Get-TestContext
        $global:WinDevState.WinGet = [PSCustomObject]@{ Available = $true; Version = [version]'1.9'; Message = '' }
        $script:calls = New-Object System.Collections.ArrayList
        $script:codes = New-Object System.Collections.Queue
        Mock Update-SessionPath { }
        Mock Invoke-Native {
            [void]$script:calls.Add($ArgumentList -join ' ')
            [PSCustomObject]@{ ExitCode = $script:codes.Dequeue(); Output = 'noise' }
        }
    }

    It 'maps exit code <code> to <status>' -ForEach @(
        @{ code = 0; status = 'installed' }
        @{ code = -1978335189; status = 'already-present' }
        @{ code = -1978335135; status = 'already-present' }
        @{ code = -1978334963; status = 'already-present' }
        @{ code = -1978334967; status = 'installed' }
        @{ code = 3010; status = 'installed' }
        @{ code = -1978334966; status = 'failed' }
        @{ code = -1978335212; status = 'failed' }
        @{ code = 1; status = 'failed' }
    ) {
        $script:codes.Enqueue($code)
        $result = @(Install-WinGetPackage -Context $context -Id 'A.B')
        $result.Count | Should -Be 1
        $result[0].Status | Should -Be $status
        $context.State.RebootRequired | Should -Be ($code -in 3010, -1978334967, -1978334966)
    }

    It 'explains an unknown failure with its hexadecimal code' {
        $script:codes.Enqueue(-1978335231)
        (Install-WinGetPackage -Context $context -Id 'A.B').Message | Should -Match '0x8A150001'
    }

    It 'retries without a scope the package does not offer' {
        $script:codes.Enqueue(-1978335216); $script:codes.Enqueue(0)
        (Install-WinGetPackage -Context $context -Id 'A.B' -Scope user).Status | Should -Be 'installed'
        $script:calls[0] | Should -Match '--scope user'
        $script:calls[1] | Should -Not -Match '--scope'
    }

    It 'refreshes a broken source once, then gives up' {
        foreach ($code in -1978335163, 0, -1978335163) { $script:codes.Enqueue($code) }
        (Install-WinGetPackage -Context $context -Id 'A.B').Status | Should -Be 'failed'
        $script:calls[1] | Should -Be 'source update'
        $script:calls.Count | Should -Be 3
    }

    It 'upgrades in update mode, and skips a package WinGet did not install' {
        $script:codes.Enqueue(0); $script:codes.Enqueue(-1978335212)
        (Install-WinGetPackage -Context $context -Id 'A.B' -Update).Status | Should -Be 'updated'
        $script:calls[0] | Should -Match '^upgrade '
        (Install-WinGetPackage -Context $context -Id 'A.B' -Update).Status | Should -Be 'skipped'
    }

    It 'runs nothing in a dry run' {
        (Install-WinGetPackage -Context (Get-TestContext @{ DryRun = $true }) -Id 'A.B').Status | Should -Be 'planned'
        $script:calls.Count | Should -Be 0
    }
}

Describe 'Initialize-WinGet' {
    BeforeEach {
        Reset-TestState
        Mock Test-IsWindows { $true }
        Mock Repair-WinGet { $script:repaired = $true }
        $script:repaired = $false
    }

    It 'repairs a missing WinGet once and continues' {
        Mock Get-WinGetVersion { if ($script:repaired) { [version]'1.10.1' } else { $null } }
        (Initialize-WinGet -Context (Get-TestContext)).Available | Should -BeTrue
        [void](Initialize-WinGet -Context (Get-TestContext))
        Should -Invoke Repair-WinGet -Times 1 -Exactly
    }

    It 'explains what to do when the repair does not help' {
        Mock Get-WinGetVersion { $null }
        $state = Initialize-WinGet -Context (Get-TestContext)
        $state.Available | Should -BeFalse
        $state.Message | Should -Match 'App Installer'
    }

    It 'never repairs in a dry run' {
        Mock Get-WinGetVersion { $null }
        [void](Initialize-WinGet -Context (Get-TestContext @{ DryRun = $true }))
        Should -Invoke Repair-WinGet -Times 0
    }
}

Describe 'Get-WinGetInstalledPackage' {
    It 'reads one export and tries a broken one only once' {
        Reset-TestState
        $global:WinDevState.WinGet = [PSCustomObject]@{ Available = $true; Version = [version]'1.9'; Message = '' }
        Mock Invoke-Native {
            Write-TestFile $ArgumentList[2] '{"Sources":[{"Packages":[{"PackageIdentifier":"Git.Git","Version":"2.5"},{"PackageIdentifier":"A.B"}]}]}'
            [PSCustomObject]@{ ExitCode = 0; Output = '' }
        }
        $context = Get-TestContext
        (Get-WinGetInstalledPackage -Context $context)['git.git'] | Should -Be '2.5'
        Test-WinGetPackageInstalled -Context $context -Id 'A.B' | Should -BeTrue
        Test-WinGetPackageInstalled -Context $context -Id 'C.D' | Should -BeFalse
        Should -Invoke Invoke-Native -Times 1 -Exactly
    }
}

Describe 'Get-ExpectedChecksum' {
    BeforeAll { $hash = 'AB' * 32; $other = 'cd' * 32 }
    It 'reads "<format>"' -ForEach @(
        @{ format = '{0}  tool.zip' }, @{ format = '{0} *tool.zip' }, @{ format = '{0}  ./dist/tool.zip' }, @{ format = 'SHA256 (tool.zip) = {0}' }
    ) { Get-ExpectedChecksum -Text ("$other  other-tool.zip`r`n" + ($format -f $hash) + "`r`n") -FileName 'tool.zip' | Should -BeExactly $hash.ToLower() }

    It 'does not accept a similar name' {
        Get-ExpectedChecksum -Text "$hash  tool.zip.sig`n$hash  my-tool.zip`n$hash  toolXzip" -FileName 'tool.zip' | Should -BeNullOrEmpty
    }

    It 'accepts a bare hash only from a file named after the asset' {
        Get-ExpectedChecksum -Text "$hash`n" -FileName 'tool.zip' -ChecksumFileName 'tool.zip.sha256' | Should -BeExactly $hash.ToLower()
        Get-ExpectedChecksum -Text "$hash`n" -FileName 'tool.zip' -ChecksumFileName 'checksums.txt' | Should -BeNullOrEmpty
    }

    It 'reads SHA-512' { (Get-ExpectedChecksum -Text ('ef' * 64 + '  tool.zip') -FileName 'tool.zip').Length | Should -Be 128 }
}

Describe 'Install-GitHubBinary' {
    BeforeEach {
        Reset-TestState
        $context = Get-TestContext @{ ToolsBin = (Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))) }
        $script:payload = 'program v1'
        $script:published = $null
        $script:assetNames = @('tool-x64.exe', 'checksums.txt')
        $request = @{ Context = $context; Repo = 'o/tool'; Binary = 'tool'; Assets = @{ x64 = '^tool-x64\.exe$'; arm64 = '^tool-arm64\.exe$' }; Checksums = '^checksums\.txt$' }
        $target = Join-Path $context.ToolsBin 'tool.exe'
        Mock Add-UserPathEntry { $true }
        Mock Get-GitHubLatestRelease {
            [PSCustomObject]@{ tag_name = 'v1'; assets = @($script:assetNames | ForEach-Object { [PSCustomObject]@{ name = $_; browser_download_url = "https://example.test/$_" } }) }
        }
        Mock Save-WebFile {
            if ($Uri -like '*checksums.txt') {
                $hash = $script:published
                if (-not $hash) {
                    $sha = [System.Security.Cryptography.SHA256]::Create()
                    $hash = -join ($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($script:payload)) | ForEach-Object { $_.ToString('x2') })
                }
                Write-TestFile $OutFile (($script:assetNames | ForEach-Object { "$hash  $_" }) -join "`n")
            } else {
                Write-TestFile $OutFile $script:payload
            }
        }
    }

    It 'installs a verified download and returns one object' {
        $result = @(Install-GitHubBinary @request)
        $result.Count | Should -Be 1
        $result[0].Status | Should -Be 'installed'
        Read-TextFile $target | Should -Be 'program v1'
    }

    It 'discards a download whose checksum differs' {
        $script:published = 'ab' * 32
        $result = Install-GitHubBinary @request
        $result.Status | Should -Be 'failed'
        $result.Message | Should -Match 'Checksum mismatch'
        Test-Path $target | Should -BeFalse
    }

    It 'fails without a published checksum' {
        $script:assetNames = @('tool-x64.exe')
        $result = Install-GitHubBinary @request
        $result.Status | Should -Be 'failed'
        $result.Message | Should -Match 'no checksum file'
    }

    It 'uses the native ARM64 build, or x64 when there is none' {
        $context.Architecture = 'arm64'
        (Install-GitHubBinary @request).Status | Should -Be 'installed'
        $script:assetNames = @('tool-x64.exe', 'tool-arm64.exe', 'checksums.txt')
        [void](Install-GitHubBinary @request)
        Should -Invoke Save-WebFile -Times 1 -Exactly -ParameterFilter { $Uri -like '*tool-arm64.exe' }
    }

    It 'updates only when the program changed' {
        [void](Install-GitHubBinary @request)
        (Install-GitHubBinary @request -Update).Status | Should -Be 'already-present'
        $script:payload = 'program v2'
        (Install-GitHubBinary @request -Update).Status | Should -Be 'updated'
        Read-TextFile $target | Should -Be 'program v2'
        Test-Path "$target.old" | Should -BeFalse
    }

    It 'finds the program inside a zip, including under a platform name' {
        $staging = Join-Path $TestDrive 'staging'
        [void](New-Item -ItemType Directory -Path "$staging/inner" -Force)
        Write-TestFile "$staging/inner/tool-windows-amd64.exe" 'zipped'
        $zip = Join-Path $TestDrive 'made.zip'
        Compress-Archive -Path "$staging/*" -DestinationPath $zip -Force
        $script:assetNames = @('tool.zip', 'checksums.txt')
        $script:published = (Get-FileHash $zip).Hash
        Mock Save-WebFile { Copy-Item $zip $OutFile } -ParameterFilter { $Uri -like '*tool.zip' }
        $request.Assets = @{ x64 = '^tool\.zip$' }
        (Install-GitHubBinary @request).Status | Should -Be 'installed'
        Read-TextFile $target | Should -Be 'zipped'
    }

    It 'downloads nothing in a dry run' {
        $context.DryRun = $true
        (Install-GitHubBinary @request).Status | Should -Be 'planned'
        Should -Invoke Get-GitHubLatestRelease -Times 0
    }
}

Describe 'Vendor scripts and downloads' {
    BeforeEach { Reset-TestState; $context = Get-TestContext }

    It 'refuses plain http' { { Save-WebFile -Uri 'http://example.test/x' -OutFile 'x' } | Should -Throw '*insecure*' }

    It 'reports the vendor script''s exit code' -ForEach @(@{ code = 0; status = 'installed' }, @{ code = 9; status = 'failed' }) {
        Mock Save-WebFile { Write-TestFile $OutFile "'working'; exit $code" }
        $result = @(Install-FromScriptUrl -Context $context -Url 'https://example.test/i.ps1')
        $result.Count | Should -Be 1
        $result[0].Status | Should -Be $status
    }

    It 'does not run a web page' {
        Mock Save-WebFile { Write-TestFile $OutFile '<!DOCTYPE html><html></html>' }
        (Install-FromScriptUrl -Context $context -Url 'https://example.test/i.ps1').Message | Should -Match 'did not return'
    }
}

Describe 'WinGet source agreements' {
    BeforeEach {
        Reset-TestState
        $script:calls = New-Object System.Collections.ArrayList
        Mock Invoke-Native { [void]$script:calls.Add($ArgumentList -join ' '); [PSCustomObject]@{ ExitCode = -1978335162; Output = '' } }
        $global:WinDevState.WinGet = [PSCustomObject]@{ Available = $true; Version = [version]'1.9'; Message = '' }
    }

    It 'are not accepted in a dry run; the answer is unknown, after one attempt' {
        $dry = Get-TestContext @{ DryRun = $true }
        foreach ($id in 'A.B', 'C.D') { Test-WinGetPackageInstalled -Context $dry -Id $id | Should -Be $null }
        $script:calls.Count | Should -Be 1
        $script:calls[0] | Should -Not -Match 'accept'
        $script:calls[0] | Should -Match '--disable-interactivity'
    }

    It 'are not risked with a WinGet too old to be told not to ask' {
        $global:WinDevState.WinGet.Version = [version]'1.3'
        Test-WinGetPackageInstalled -Context (Get-TestContext @{ DryRun = $true }) -Id 'A.B' | Should -Be $null
        $script:calls.Count | Should -Be 0
    }

    It 'are accepted in a real run' {
        [void](Test-WinGetPackageInstalled -Context (Get-TestContext) -Id 'A.B')
        $script:calls[0] | Should -Match '--accept-source-agreements'
    }
}
