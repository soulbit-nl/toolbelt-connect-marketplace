#Requires -Version 5.1
<#
.SYNOPSIS
    Puts SoulBit Toolbelt Connect in your Microsoft Intune with one command: the apps, their settings and the first group.
.DESCRIPTION
    INSTALL.md says when to run it (C390). The page Device setup in your console shows the whole command with your own values
    in it. Run that on your own Windows PC, in the folder of SoulBit's delivery, which holds this script and the installers.

    In your Intune it makes these, or brings them up to date when it made them before:
      - Toolbelt Connect as a Windows app (Win32), which installs Endpoint Toolbelt first;
      - Endpoint Toolbelt as a Windows app (Win32), only when your Intune does not have it;
      - one custom configuration profile with the settings of Toolbelt Connect;
      - the assignment of that app and that profile to one group.
    It changes nothing else and removes nothing.

    Repeatable. Run it again to repair what somebody changed, with a new enrollment token, for the next group (-Group), or
    after an update of Toolbelt Connect: the new installer then takes the place of the old one in the same app, and in the
    apps it made for shared and unattended devices.
    -WhatIf shows what it would do and changes nothing.

    It works under your own sign-in, through Microsoft's module Microsoft.Graph.Authentication, and stops before it changes
    anything when you signed in to another tenant. It keeps no password and no sign-in, and sends nothing to SoulBit.
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\connect-intune.ps1 -Address https://connect.soulbit.example -Tenant <tenant-id> -Stamp soulbit -Version 0.91.0 -CommandKeys <key> -EnrollmentToken <token>
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\connect-intune.ps1 -Address https://connect.soulbit.example -Tenant <tenant-id> -Stamp soulbit -Version 0.91.0 -CommandKeys <key> -Group 'All Windows laptops'
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    # The address of your console.
    [Parameter(Mandatory)] [uri]$Address,
    # Your Microsoft Entra tenant ID.
    [Parameter(Mandatory)] [guid]$Tenant,
    # The short name of your installation.
    [Parameter(Mandatory)] [string]$Stamp,
    # The version your Toolbelt Connect runs; the installer beside this script must be the same.
    [Parameter(Mandatory)] [string]$Version,
    # The keys with which a device checks that a command is yours: one, or two with a comma between them.
    [Parameter(Mandatory)] [string]$CommandKeys,
    # A new enrollment token. Left out: the app in Intune keeps the one it has.
    [string]$EnrollmentToken = '',
    # The kind of device the token is for. Shared and unattended devices get an app and a profile of their own. Left out:
    # personal devices, and what the script made before for the other two.
    [ValidateSet('Personal', 'Shared', 'Unattended')] [string]$DeviceClass = 'Personal',
    # The Entra ID group that gets Toolbelt Connect too, by name or object ID. Left out: the group of test devices that
    # connect-setup.sh made, and only while the app has no group yet.
    [string]$Group = '',
    # The folder with the installers. Left out: the folder of this script.
    [string]$Folder = '',
    # Sign in with a code in a browser. Azure Cloud Shell needs it, and gets it by itself.
    [switch]$UseDeviceCode
)

$ErrorActionPreference = 'Stop'
# The progress bar of Windows PowerShell makes an upload many times slower.
$ProgressPreference = 'SilentlyContinue'
Set-StrictMode -Version 1.0
$cmdlet = $PSCmdlet

# The settings as a policy template that Windows takes from the profile itself, so nobody imports a file first
# (https://learn.microsoft.com/windows/client-management/win32-and-centennial-app-policy-configuration).
# Never change this text or its name once it is out: Windows does not replace a template it has. A new setting comes in a
# second template with a name of its own.
$templateUri = './Device/Vendor/MSFT/Policy/ConfigOperations/ADMXInstall/SoulBitToolbeltConnect/Policy/ConnectIntune1'
$settingUri = './Device/Vendor/MSFT/Policy/Config/SoulBitToolbeltConnect~Policy~ToolbeltConnect'
$template = @'
<policyDefinitions revision="1.0" schemaVersion="1.0">
  <categories>
    <category name="ToolbeltConnect" />
  </categories>
  <policies>
    <policy name="Enabled" class="Machine" displayName="$(string.Enabled)" explainText="$(string.Enabled_Help)" key="Software\Policies\SoulBit\ToolbeltConnect" valueName="Enabled">
      <parentCategory ref="ToolbeltConnect" />
      <supportedOn ref="windows:SUPPORTED_Windows_10_0" />
      <enabledValue><decimal value="1" /></enabledValue>
      <disabledValue><decimal value="0" /></disabledValue>
    </policy>
    <policy name="StampUrl" class="Machine" displayName="$(string.StampUrl)" explainText="$(string.StampUrl_Help)" presentation="$(presentation.StampUrl)" key="Software\Policies\SoulBit\ToolbeltConnect">
      <parentCategory ref="ToolbeltConnect" />
      <supportedOn ref="windows:SUPPORTED_Windows_10_0" />
      <elements><text id="StampUrl" valueName="StampUrl" required="true" /></elements>
    </policy>
    <policy name="CommandKeys" class="Machine" displayName="$(string.CommandKeys)" explainText="$(string.CommandKeys_Help)" presentation="$(presentation.CommandKeys)" key="Software\Policies\SoulBit\ToolbeltConnect">
      <parentCategory ref="ToolbeltConnect" />
      <supportedOn ref="windows:SUPPORTED_Windows_10_0" />
      <elements><multiText id="CommandKeys" valueName="CommandKeys" required="true" /></elements>
    </policy>
    <policy name="DeviceClass" class="Machine" displayName="$(string.DeviceClass)" explainText="$(string.DeviceClass_Help)" presentation="$(presentation.DeviceClass)" key="Software\Policies\SoulBit\ToolbeltConnect">
      <parentCategory ref="ToolbeltConnect" />
      <supportedOn ref="windows:SUPPORTED_Windows_10_0" />
      <elements><text id="DeviceClass" valueName="DeviceClass" required="true" /></elements>
    </policy>
    <policy name="TrustedServiceCaller" class="Machine" displayName="$(string.TrustedServiceCaller)" explainText="$(string.TrustedServiceCaller_Help)" presentation="$(presentation.TrustedServiceCaller)" key="Software\Policies\EndpointToolbelt">
      <parentCategory ref="ToolbeltConnect" />
      <supportedOn ref="windows:SUPPORTED_Windows_10_0" />
      <elements><text id="TrustedServiceCaller" valueName="TrustedServiceCaller" required="true" /></elements>
    </policy>
  </policies>
</policyDefinitions>
'@ -replace '\r?\n *', ''

function Write-Step([string]$Text) { Write-Host "`n==> $Text" -ForegroundColor Cyan }
function Write-Note([string]$Text) { Write-Host "    $Text" }
function Write-Attention([string]$Text) { Write-Host "    Look at this: $Text" -ForegroundColor Yellow }

# ---------------------------------------------------------------------------------------------
# Microsoft Graph

function Connect-Graph {
    # Windows PowerShell can start without TLS 1.2, which the PowerShell Gallery and Microsoft's storage ask for.
    if ([int][Net.ServicePointManager]::SecurityProtocol) {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    }
    $module = 'Microsoft.Graph.Authentication'
    $oldest = [version]'2.0'
    if (-not (Get-Module -ListAvailable $module | Where-Object { $_.Version -ge $oldest })) {
        Write-Note "Microsoft's PowerShell module $module is not on this computer."
        if ((Read-Host '    Install it now for your own account, from the PowerShell Gallery? (y/n)') -notmatch '^\s*y') {
            throw "the script needs that module. You can install it yourself: Install-Module $module -Scope CurrentUser"
        }
        if ($PSVersionTable.PSVersion.Major -lt 6) {
            $null = Install-PackageProvider NuGet -MinimumVersion 2.8.5.201 -Scope CurrentUser -Force -WhatIf:$false -Confirm:$false
        }
        Install-Module $module -Repository PSGallery -Scope CurrentUser -Force -AllowClobber -WhatIf:$false -Confirm:$false
    }
    Import-Module $module -MinimumVersion $oldest

    $signIn = @{
        TenantId = "$Tenant"; ContextScope = 'Process'; NoWelcome = $true
        Scopes = 'DeviceManagementApps.ReadWrite.All', 'DeviceManagementConfiguration.ReadWrite.All', 'GroupMember.Read.All'
    }
    if ($UseDeviceCode -or $env:ACC_CLOUD) { $signIn.UseDeviceCode = $true }
    Write-Note 'Sign in with an account that has the role Intune Administrator. The window can open behind this one.'
    Connect-MgGraph @signIn | Out-Host
    $account = Get-MgContext
    if (-not $account) { throw 'nobody signed in.' }
    if ([guid]$account.TenantId -ne $Tenant) { throw "you signed in to tenant $($account.TenantId), not to $Tenant. Nothing was changed." }
    Write-Note "signed in to tenant $Tenant"
}
function Invoke-Graph([string]$Method, [string]$Path, $Body) {
    # Answers what Microsoft Graph answers; a refusal stops the script with one readable sentence.
    $call = @{ Method = $Method; Uri = $Path; OutputType = 'PSObject'; SkipHttpErrorCheck = $true; StatusCodeVariable = 'status' }
    if ($null -ne $Body) { $call.Body = ConvertTo-Json -InputObject $Body -Depth 10 -Compress; $call.ContentType = 'application/json' }
    $answer = Invoke-MgGraphRequest @call
    if ([int]$status -lt 400) { return $answer }

    $what = "$Method $(($Path -split '\?')[0])"
    if ([int]$status -eq 403) { throw "your account may not do this ($what). It needs the role Intune Administrator; activate it first if you use Privileged Identity Management." }
    # Intune packs its own answer as text in that of Microsoft Graph.
    $text = "$($answer.error.message)"
    if ($text.StartsWith('{')) { $text = "$((ConvertFrom-Json $text).Message)" }
    throw "Microsoft Graph answered $([int]$status) to ${what}: $(($text -split ' - Operation ID')[0])"
}
function Get-GraphList([string]$Path) {
    while ($Path) {
        $page = Invoke-Graph GET $Path
        $page.value
        $Path = $page.'@odata.nextLink' -replace '^https://[^/]+/', ''
    }
}

# ---------------------------------------------------------------------------------------------
# The installers

function Get-Sha256([string]$Path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $file = [IO.File]::OpenRead($Path)
    try { , $sha.ComputeHash($file) } finally { $file.Dispose(); $sha.Dispose() }
}
function Find-Installer([string]$Name, [string]$Wanted) {
    # A browser can add " (1)" to a file it saves twice; inside Intune the installer has its own name again.
    $installer = $(foreach ($file in Get-ChildItem -LiteralPath $Folder -File) {
            if ($file.Name -match "^$Name-(\d+\.\d+\.\d+)-x64.*\.msi$" -and (-not $Wanted -or $Matches[1] -eq $Wanted)) {
                [pscustomobject]@{ Path = $file.FullName; Version = [version]$Matches[1]; Name = "$Name-$($Matches[1])-x64.msi"; Logo = Join-Path $Folder "$Name-512.png"; Hash = '' }
            }
        }) | Sort-Object Version, Path | Select-Object -Last 1
    if (-not $installer) { return }
    $installer.Hash = [BitConverter]::ToString((Get-Sha256 $installer.Path)).Replace('-', '').ToLowerInvariant()
    $list = "$($installer.Path).sha256", (Join-Path $Folder "$($installer.Name).sha256") | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $list) { Write-Attention "$($installer.Name) has no checksum file (.sha256) beside it, so it was not checked." }
    elseif ("$(Get-Content -LiteralPath $list -TotalCount 1)" -notmatch "^\s*$($installer.Hash)\b") { throw "$($installer.Name) is not the file that SoulBit delivered: its checksum differs. Copy it from the delivery again." }
    else { Write-Note "$($installer.Name): the checksum is right" }
    $installer
}
function New-IntunePackage($Installer, [string]$Work) {
    # Intune takes an app as a zip that is encrypted before it leaves this computer: a code over the rest (32 bytes), the
    # start value (16 bytes) and the zip in AES-256. The keys go to Intune only.
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $zip = Join-Path $Work 'app.zip'
    $archive = [IO.Compression.ZipFile]::Open($zip, 'Create')
    try { $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $Installer.Path, $Installer.Name) }
    finally { $archive.Dispose() }

    $aes = [Security.Cryptography.Aes]::Create()
    $aes.KeySize = 256
    $aes.GenerateKey()
    $macKey = $aes.Key
    $aes.GenerateKey()
    $aes.GenerateIV()
    $path = Join-Path $Work 'app.intunewin'
    $target = [IO.File]::Create($path)
    try {
        $target.Write([byte[]]::new(32), 0, 32)
        $target.Write($aes.IV, 0, 16)
        $source = [IO.File]::OpenRead($zip)
        try {
            $cipher = [Security.Cryptography.CryptoStream]::new($target, $aes.CreateEncryptor(), 'Write')
            $source.CopyTo($cipher)
            $cipher.FlushFinalBlock()
        }
        finally { $source.Dispose() }
        $target.Position = 32
        $code = [Security.Cryptography.HMACSHA256]::new($macKey).ComputeHash($target)
        $target.Position = 0
        $target.Write($code, 0, 32)
    }
    finally { $target.Dispose() }
    @{
        Path = $path; Size = ([IO.FileInfo]$zip).Length; SizeEncrypted = ([IO.FileInfo]$path).Length
        Encryption = [ordered]@{
            '@odata.type' = '#microsoft.graph.fileEncryptionInfo'; profileIdentifier = 'ProfileVersion1'
            encryptionKey = [Convert]::ToBase64String($aes.Key); initializationVector = [Convert]::ToBase64String($aes.IV)
            macKey = [Convert]::ToBase64String($macKey); mac = [Convert]::ToBase64String($code)
            fileDigestAlgorithm = 'SHA256'; fileDigest = [Convert]::ToBase64String((Get-Sha256 $zip))
        }
    }
}
function Send-Part([string]$Uri, $Body, [string]$Type) {
    for ($try = 1; $true; $try++) {
        try {
            $null = Invoke-WebRequest -Method Put -Uri $Uri -Headers @{ 'x-ms-version' = '2020-04-08' } -Body $Body -ContentType $Type -UseBasicParsing -TimeoutSec 300
            return
        }
        catch {
            # The address gives the right to write, so only the reason is told.
            if ($try -ge 4) { throw "the upload to Microsoft's storage failed: $($_.Exception.Message)" }
            Start-Sleep -Seconds (3 * $try)
        }
    }
}
function Wait-Upload([string]$File, [string]$Wanted) {
    for ($try = 0; $try -lt 120; $try++) {
        $now = Invoke-Graph GET $File
        if ($now.uploadState -eq $Wanted) { return $now }
        if ($now.uploadState -match '(Failed|TimedOut)$|^error$') { throw "Intune could not take in the installer ($($now.uploadState))." }
        Start-Sleep -Seconds 3
    }
    throw 'Intune did not take in the installer within 6 minutes.'
}
function Send-Content([string]$AppId, $Installer) {
    # Uploads the installer as new content of the app; answers its number. The app does not use it yet.
    $work = Join-Path ([IO.Path]::GetTempPath()) "connect-intune-$([guid]::NewGuid().ToString('N'))"
    $null = New-Item -ItemType Directory $work -Confirm:$false
    try {
        $package = New-IntunePackage $Installer $work
        Write-Note ('uploading {0} ({1:n1} MB)' -f $Installer.Name, ($package.SizeEncrypted / 1MB))
        $contents = "v1.0/deviceAppManagement/mobileApps/$AppId/microsoft.graph.win32LobApp/contentVersions"
        $content = Invoke-Graph POST $contents @{ '@odata.type' = '#microsoft.graph.mobileAppContent' }
        $file = Invoke-Graph POST "$contents/$($content.id)/files" ([ordered]@{
                '@odata.type' = '#microsoft.graph.mobileAppContentFile'; name = 'IntunePackage.intunewin'
                size = $package.Size; sizeEncrypted = $package.SizeEncrypted; manifest = $null; isDependency = $false
            })
        $path = "$contents/$($content.id)/files/$($file.id)"
        $storage = (Wait-Upload $path 'azureStorageUriRequestSuccess').azureStorageUri

        $list = '<?xml version="1.0" encoding="utf-8"?><BlockList>'
        $source = [IO.File]::OpenRead($package.Path)
        try {
            $buffer = [byte[]]::new(4MB)
            for ($i = 0; ($read = $source.Read($buffer, 0, $buffer.Length)) -gt 0; $i++) {
                $part = [byte[]]::new($read)
                [Array]::Copy($buffer, $part, $read)
                $id = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes('block-{0:d6}' -f $i))
                Send-Part "$storage&comp=block&blockid=$([uri]::EscapeDataString($id))" $part 'application/octet-stream'
                $list += "<Latest>$id</Latest>"
            }
        }
        finally { $source.Dispose() }
        Send-Part "$storage&comp=blocklist" "$list</BlockList>" 'application/xml'

        $null = Invoke-Graph POST "$path/commit" @{ fileEncryptionInfo = $package.Encryption }
        $null = Wait-Upload $path 'commitFileSuccess'
        "$($content.id)"
    }
    finally { Remove-Item -LiteralPath $work -Recurse -Force -Confirm:$false }
}

# ---------------------------------------------------------------------------------------------
# What the script keeps in Intune. A line in the notes of an app and in the description of a profile says that it is the
# script's own, whatever its name is now.

function Get-Key([string]$Kind) { "connect/$Stamp/$Kind" }
function Get-Name([string]$Kind) { if ($Kind -eq 'Personal') { "Toolbelt Connect ($Stamp)" } else { "Toolbelt Connect ($Stamp, $($Kind.ToLowerInvariant()) devices)" } }
function Get-Marker([string]$Key) { "[connect-intune.ps1 $Key]" }
function Select-Own($Items, [string]$Property, [string]$Key) {
    $own = @($Items | Where-Object { "$($_.$Property)".Contains((Get-Marker $Key)) })
    if ($own.Count -gt 1) { throw "$($own.displayName -join ' and ') both carry the line $(Get-Marker $Key). Delete the one in Intune that is not assigned." }
    $own | Select-Object -First 1
}
function Get-AppVersion($App) { @($App.rules)[0].comparisonValue -as [version] }
function Publish-App($Own, $Installer, [hashtable]$About) {
    # Makes one Windows app or brings it up to date, and answers it. An app that -WhatIf kept from being made has no id.
    $rule = [ordered]@{
        '@odata.type' = '#microsoft.graph.win32LobAppFileSystemRule'; ruleType = 'detection'; path = $About.Path; fileOrFolderName = $About.File
        check32BitOn64System = $false; operationType = 'version'; operator = 'greaterThanOrEqual'; comparisonValue = "$($Installer.Version)"
    }
    $wanted = [ordered]@{
        fileName = [IO.Path]::ChangeExtension($Installer.Name, '.intunewin'); setupFilePath = $Installer.Name
        installCommandLine = "msiexec /i `"$($Installer.Name)`" /qn /norestart$($About.Options)"
        uninstallCommandLine = "msiexec /x `"$($Installer.Name)`" /qn /norestart"
    }
    $marker = "$(Get-Marker $About.Key) Keep this line: the script knows its app by it. Installer: "
    $app = $Own
    if ($app) {
        $sameContent = $app.committedContentVersion -and "$($app.notes)".Contains("$marker$($Installer.Hash)")
        $rules = @($app.rules)
        $sameRule = $rules.Count -eq 1 -and -not ($rule.Keys | Where-Object { "$($rule[$_])" -cne "$($rules[0].$_)" })
        if ($sameContent -and $sameRule -and -not ($wanted.Keys | Where-Object { $wanted[$_] -cne $app.$_ })) {
            Write-Note "$($app.displayName): version $($Installer.Version) is there already"
            return $app
        }
        if (-not $cmdlet.ShouldProcess($app.displayName, "Bring the app to version $($Installer.Version)")) { return $app }
    }
    else {
        if (-not $cmdlet.ShouldProcess($About.Name, "Make the app, version $($Installer.Version)")) { return [pscustomobject]@{ displayName = $About.Name; id = '' } }
        # An app starts without content. When something stops the upload, the next run finds the app by its marker and goes on.
        $sameContent = $false
        $body = [ordered]@{
            '@odata.type' = '#microsoft.graph.win32LobApp'; displayName = $About.Name; description = $About.Text; publisher = 'SoulBit'; developer = 'SoulBit'
            informationUrl = $About.Link; notes = "${marker}none"; isFeatured = $false
            allowedArchitectures = 'x64'; minimumSupportedWindowsRelease = '1809'; rules = @($rule)
            installExperience = [ordered]@{ '@odata.type' = '#microsoft.graph.win32LobAppInstallExperience'; runAsAccount = 'system'; deviceRestartBehavior = 'suppress' }
            returnCodes = @(foreach ($code in (0, 'success'), (1707, 'success'), (3010, 'softReboot'), (1641, 'hardReboot'), (1618, 'retry')) {
                    [ordered]@{ '@odata.type' = '#microsoft.graph.win32LobAppReturnCode'; returnCode = $code[0]; type = $code[1] }
                })
        }
        foreach ($property in $wanted.Keys) { $body[$property] = $wanted[$property] }
        if (Test-Path -LiteralPath $Installer.Logo) {
            $body.largeIcon = [ordered]@{ '@odata.type' = '#microsoft.graph.mimeContent'; type = 'image/png'; value = [Convert]::ToBase64String([IO.File]::ReadAllBytes($Installer.Logo)) }
        }
        $app = Invoke-Graph POST 'v1.0/deviceAppManagement/mobileApps' $body
    }

    # Everything new goes in with one change, so no device sees the new detection beside the old installer.
    $change = [ordered]@{ '@odata.type' = '#microsoft.graph.win32LobApp' }
    if (-not $sameContent) { $change.committedContentVersion = Send-Content $app.id $Installer }
    foreach ($property in $wanted.Keys) { $change[$property] = $wanted[$property] }
    $change.rules = @($rule)
    $change.notes = [regex]::Replace("$($app.notes)", "$([regex]::Escape((Get-Marker $About.Key)))[^\r\n]*", "$marker$($Installer.Hash)")
    $null = Invoke-Graph PATCH "v1.0/deviceAppManagement/mobileApps/$($app.id)" $change
    for ($try = 0; $true; $try++) {
        $app = Invoke-Graph GET "v1.0/deviceAppManagement/mobileApps/$($app.id)"
        if ($app.publishingState -eq 'published') { break }
        if ($try -ge 60) { throw "Intune is still taking in $($app.displayName). Wait a few minutes." }
        Start-Sleep -Seconds 3
    }
    Write-Note "$($app.displayName): version $($Installer.Version) is in Intune"
    $app
}
function Publish-Toolbelt($Apps, $Installer, $To) {
    # Answers the app that Toolbelt Connect lets Intune install first, or nothing when Intune cannot do that.
    $own = Select-Own $Apps 'notes' 'endpoint-toolbelt'
    $others = @($Apps | Where-Object { "$($_.displayName) $($_.fileName)" -match 'Endpoint ?Toolbelt' })
    if (-not $own -and $others) {
        # The organization's own app stays as it is.
        Write-Note "$($others.displayName -join ' and '): already in your Intune, and stays as it is"
        if ($others.Count -gt 1) { Write-Attention 'that is more than one. Give Toolbelt Connect the right one as a dependency yourself, with Automatically install on Yes.' }
        elseif ($others[0].'@odata.type' -eq '#microsoft.graph.win32LobApp') { return $others[0] }
        else { Write-Attention "it is a line-of-business app, which cannot be a dependency. Assign it to $(if ($To) { $To.displayName } else { 'the same groups' }) as well: Toolbelt Connect installs once it is there." }
        return
    }
    if ($own) { $own = Invoke-Graph GET "v1.0/deviceAppManagement/mobileApps/$($own.id)" }
    elseif (-not $Installer) { throw "your Intune does not have Endpoint Toolbelt yet, and its installer EndpointToolbelt-<version>-x64.msi is not in $Folder." }
    if (-not $Installer -or (Get-AppVersion $own) -gt $Installer.Version) {
        Write-Note "$($own.displayName): stays at version $(Get-AppVersion $own)"
        return $own
    }
    Publish-App $own $Installer @{
        Key = 'endpoint-toolbelt'; Name = 'Endpoint Toolbelt'; Link = 'https://github.com/soulbit-nl/endpoint-toolbelt'
        Text = 'Checks and repairs Windows on the device itself. Open source, by SoulBit. Toolbelt Connect works through it.'
        Path = '%ProgramFiles%\SoulBit\Endpoint Toolbelt'; File = 'EndpointToolbelt.Service.exe'
    }
}
function Set-Dependency($App, $On) {
    # Microsoft offers dependencies in the beta version of Graph only.
    $path = "beta/deviceAppManagement/mobileApps/$($App.id)"
    try {
        $relations = @(if ($App.id) { Get-GraphList "$path/relationships" | Where-Object { $_.targetType -ne 'parent' } })
        if ($relations | Where-Object { $_.targetId -eq $On.id -and $_.dependencyType -eq 'autoInstall' }) { return }
        if (-not $cmdlet.ShouldProcess($App.displayName, "Install $($On.displayName) first") -or -not $App.id) { return }
        # The call replaces the whole list, so what is there goes along.
        $list = @(foreach ($relation in $relations | Where-Object { $_.targetId -ne $On.id }) {
                $keep = [ordered]@{ '@odata.type' = $relation.'@odata.type'; targetId = $relation.targetId }
                foreach ($kind in 'dependencyType', 'supersedenceType') { if ($relation.$kind) { $keep[$kind] = $relation.$kind } }
                $keep
            }) + @([ordered]@{ '@odata.type' = '#microsoft.graph.mobileAppDependency'; targetId = $On.id; dependencyType = 'autoInstall' })
        $null = Invoke-Graph POST "$path/updateRelationships" @{ relationships = $list }
        Write-Note "$($App.displayName): Intune installs $($On.displayName) first"
    }
    catch {
        Write-Attention "Intune did not take $($On.displayName) as a dependency: $($_.Exception.Message)"
        Write-Note "Add it by hand: Apps > Windows > $($App.displayName) > Properties > Dependencies > $($On.displayName), Automatically install: Yes."
    }
}
function Publish-Profile($Own, [string]$Kind, [string[]]$Keys) {
    # Makes the configuration profile or writes it again, and answers it. One that -WhatIf kept from being made has no id.
    $values = [ordered]@{
        Enabled = 'Turn on Toolbelt Connect', ''
        StampUrl = 'Address of your Toolbelt Connect', $console
        CommandKeys = 'Command signing keys', ($Keys -join '&#xF000;')
        TrustedServiceCaller = 'Let Toolbelt Connect use Endpoint Toolbelt', 'ToolbeltConnectBroker'
    }
    if ($Kind -ne 'Personal') { $values.DeviceClass = 'Kind of device', $Kind }
    $settings = @([ordered]@{ '@odata.type' = '#microsoft.graph.omaSettingString'; displayName = 'Policy template of Toolbelt Connect'; omaUri = $templateUri; value = $template })
    $settings += foreach ($id in $values.Keys) {
        $data = if ($values[$id][1]) { "<data id=`"$id`" value=`"$($values[$id][1])`"/>" }
        [ordered]@{ '@odata.type' = '#microsoft.graph.omaSettingString'; displayName = $values[$id][0]; omaUri = "$settingUri/$id"; value = "<enabled/>$data" }
    }
    $body = [ordered]@{
        '@odata.type' = '#microsoft.graph.windows10CustomConfiguration'; omaSettings = $settings
        description = "The settings of Toolbelt Connect for $console`n$(Get-Marker (Get-Key $Kind)) Keep this line: the script knows its profile by it."
    }
    if ($Own) {
        # Intune hides the values of such a profile, so they are written again instead of compared.
        if ($cmdlet.ShouldProcess($Own.displayName, 'Write the settings')) {
            $null = Invoke-Graph PATCH "v1.0/deviceManagement/deviceConfigurations/$($Own.id)" $body
            Write-Note "$($Own.displayName): written again"
        }
        return $Own
    }
    $name = "$(Get-Name $Kind) settings"
    if (-not $cmdlet.ShouldProcess($name, 'Make the configuration profile')) { return [pscustomobject]@{ displayName = $name; id = '' } }
    $body.displayName = $name
    Invoke-Graph POST 'v1.0/deviceManagement/deviceConfigurations' $body
    Write-Note "${name}: made"
}

# ---------------------------------------------------------------------------------------------
# Who gets it

function Find-Group {
    $wanted = if ($Group) { $Group } else { "Toolbelt Connect $Stamp Test devices" }
    $id = [guid]::Empty
    $query = if ([guid]::TryParse($wanted, [ref]$id)) { "id eq '$id'" } else { "displayName eq '$($wanted.Replace("'", "''"))'" }
    $found = @(Get-GraphList "v1.0/groups?`$select=id,displayName&`$filter=$([uri]::EscapeDataString($query))")
    if ($found.Count -gt 1) { throw "there are $($found.Count) groups with the name $wanted in Entra ID. Give the object ID of the right one with -Group." }
    if (-not $found) {
        if ($Group) { throw "there is no group $wanted in Entra ID." }
        throw "there is no group $wanted in Entra ID. Run connect-setup.sh prepare again, which makes it, or name a group of your own with -Group."
    }
    Write-Note $found[0].displayName
    if (-not (Invoke-Graph GET "v1.0/groups/$($found[0].id)/members?`$select=id&`$top=1").value) { Write-Attention 'that group has no members yet. Put a test device in it: Entra admin center > Groups.' }
    $found[0]
}
function Get-Assignment($Item, [string]$Collection) { if ($Item.id) { Get-GraphList "v1.0/$Collection/$($Item.id)/assignments" } }
function Test-OtherApp($Apps, [string]$Key, $To) {
    # Two apps would bring a device their own version again and again, so this stops when the group already gets another one.
    foreach ($app in $Apps) {
        if ("$($app.notes)".Contains((Get-Marker $Key)) -or "$($app.displayName) $($app.fileName)" -notmatch 'Toolbelt ?Connect') { continue }
        $targets = @(Get-Assignment $app 'deviceAppManagement/mobileApps' | Where-Object { $_.intent -eq 'required' } | ForEach-Object { $_.target })
        $excluded = $targets | Where-Object { $_.groupId -eq $To.id -and $_.'@odata.type' -match 'exclusion' }
        if (-not $excluded -and ($targets | Where-Object { $_.groupId -eq $To.id -or $_.'@odata.type' -match 'allDevices|allLicensedUsers' })) {
            throw "$($To.displayName) already gets Toolbelt Connect from another app in Intune, $($app.displayName). Take that assignment away, or delete that app: Toolbelt Connect stays on the devices."
        }
        Write-Attention "Intune also has the app $($app.displayName). Take care that no device gets both."
    }
}
function Add-Group($Item, [string]$Collection, $To) {
    # The group joins the assignments when -Group names it, or when there are none yet. It never takes one away.
    $path = "$Collection/$($Item.id)"
    $isApp = $Collection -match 'mobileApps'
    $now = @(Get-Assignment $Item $Collection)
    $has = $now | Where-Object { $_.target.groupId -eq $To.id } | Select-Object -First 1
    if ($has) {
        if ($has.target.'@odata.type' -match 'exclusion' -or ($isApp -and $has.intent -ne 'required')) {
            Write-Attention "$($Item.displayName) stays as it is for $($To.displayName), which is not Required."
        }
        else { Write-Note "$($Item.displayName): $($To.displayName) has it" }
        return
    }
    if ($now -and -not $Group) { Write-Note "$($Item.displayName): keeps the groups it has"; return }
    if (-not $cmdlet.ShouldProcess($Item.displayName, "Assign to $($To.displayName)") -or -not $Item.id) { return }

    $target = [ordered]@{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = $To.id }
    if ($isApp) {
        $null = Invoke-Graph POST "v1.0/$path/assignments" ([ordered]@{
                '@odata.type' = '#microsoft.graph.mobileAppAssignment'; intent = 'required'; target = $target
                settings = [ordered]@{ '@odata.type' = '#microsoft.graph.win32LobAppAssignmentSettings'; notifications = 'hideAll'; deliveryOptimizationPriority = 'notConfigured' }
            })
    }
    else {
        # What is there goes along. Only the beta version of Graph knows its filters.
        $targets = @(if ($now) { Get-GraphList "beta/$path/assignments" | Where-Object { $_.source -ne 'policySets' } | ForEach-Object { $_.target } }) + @($target)
        Set-ProfileGroup $Item $targets $(if ($now) { 'beta' } else { 'v1.0' })
    }
    Write-Note "$($Item.displayName): assigned to $($To.displayName)"
}
function Set-ProfileGroup($Settings, $Targets, [string]$Graph) {
    # This call replaces the whole list.
    $list = @(foreach ($one in $Targets) { [ordered]@{ '@odata.type' = '#microsoft.graph.deviceConfigurationAssignment'; target = $one } })
    $null = Invoke-Graph POST "$Graph/deviceManagement/deviceConfigurations/$($Settings.id)/assign" @{ assignments = $list }
}
function Copy-Group($App, $Settings) {
    # An app does nothing without its settings. Settings that are made again, because somebody deleted them, get the groups
    # that have the app. Only the beta version of Graph knows the filters.
    $targets = [ordered]@{}
    foreach ($one in @(if ($App.id) { Get-GraphList "beta/deviceAppManagement/mobileApps/$($App.id)/assignments" })) {
        if ($one.intent -eq 'required') { $targets["$($one.target.'@odata.type') $($one.target.groupId)"] = $one.target }
    }
    if (-not $targets.Count -or -not $cmdlet.ShouldProcess($Settings.displayName, "Assign to the groups that have $($App.displayName)") -or -not $Settings.id) { return }
    Set-ProfileGroup $Settings $targets.Values 'beta'
    Write-Note "$($Settings.displayName): assigned to the groups that have $($App.displayName)"
}

# ---------------------------------------------------------------------------------------------

$failed = $false
try {
    if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') { throw 'App Control limits PowerShell on this computer. Run the script in Azure Cloud Shell instead; INSTALL.md says how.' }
    if (-not $Address.IsAbsoluteUri -or $Address.Scheme -ne 'https' -or $Address.UserInfo) { throw '-Address must be the address of your console, starting with https://.' }
    $console = $Address.GetLeftPart('Authority')
    if ($Stamp -cnotmatch '^[a-z0-9]{3,12}$') { throw '-Stamp must be the short name of your installation: 3 to 12 lower-case letters and digits.' }
    if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw '-Version must be the version of your Toolbelt Connect, such as 0.91.0.' }
    if ($EnrollmentToken -and $EnrollmentToken -cnotmatch '^tbc1_[A-Za-z0-9_-]+$') { throw '-EnrollmentToken is not an enrollment token: one starts with tbc1_.' }
    if ($DeviceClass -ne 'Personal' -and -not $Group) { throw "name the group with these $($DeviceClass.ToLowerInvariant()) devices with -Group." }
    $keys = @($CommandKeys -split '[\s,;]+' -ne '')
    foreach ($one in $keys) {
        # As the device checks them: one wrong key, and it refuses every command.
        $length = try { [Convert]::FromBase64String($one).Length } catch { 0 }
        if ($length -lt 64 -or $length -gt 200) { throw '-CommandKeys does not hold the keys that Device setup shows.' }
    }
    if ($keys.Count -notin 1, 2) { throw '-CommandKeys must hold one key, or two with a comma between them.' }

    Write-Step '1. The installers'
    # A default for -Folder would be empty here in Windows PowerShell.
    if (-not $Folder) { $Folder = $PSScriptRoot }
    $Folder = (Resolve-Path -LiteralPath $Folder).ProviderPath
    $connectMsi = Find-Installer 'ToolbeltConnect' $Version
    if (-not $connectMsi) { throw "the installer ToolbeltConnect-$Version-x64.msi is not in $Folder. Your Toolbelt Connect runs version $Version, so its devices need that version too." }
    $toolbeltMsi = Find-Installer 'EndpointToolbelt'

    Write-Step '2. Your sign-in'
    Connect-Graph

    Write-Step '3. The group'
    $apps = @(foreach ($type in 'win32LobApp', 'windowsMobileMSI') { Get-GraphList "v1.0/deviceAppManagement/mobileApps?`$filter=isof('microsoft.graph.$type')" })
    $profiles = @(Get-GraphList 'v1.0/deviceManagement/deviceConfigurations?$select=id,displayName,description')
    # Without a kind of device, one command after an update is enough: the apps for the other kinds come along, each with its
    # own groups and token.
    $others = @(if (-not $PSBoundParameters.ContainsKey('DeviceClass')) { 'Shared', 'Unattended' | Where-Object { Select-Own $apps 'notes' (Get-Key $_) } })
    $connect = Select-Own $apps 'notes' (Get-Key $DeviceClass)
    $kinds = @(if ($EnrollmentToken -or $Group -or -not $others -or $connect) { $DeviceClass }) + $others
    # Once the app has a group, the group of test devices is no longer needed and can be gone.
    $assigned = Get-Assignment $connect 'deviceAppManagement/mobileApps'
    $to = if ($kinds -contains $DeviceClass -and ($Group -or -not $assigned)) { Find-Group }
    if ($to) { Test-OtherApp $apps (Get-Key $DeviceClass) $to }
    elseif ($assigned) { Write-Note 'the groups that have Toolbelt Connect keep it' }
    else { Write-Note 'your Intune has Toolbelt Connect for other kinds of devices only, so no group is added' }

    Write-Step '4. Endpoint Toolbelt'
    $toolbelt = Publish-Toolbelt $apps $toolbeltMsi $to

    Write-Step '5. Toolbelt Connect'
    $now = @{}
    $tokens = @{}
    foreach ($kind in $kinds) {
        $connect = Select-Own $apps 'notes' (Get-Key $kind)
        if ($connect) {
            $connect = Invoke-Graph GET "v1.0/deviceAppManagement/mobileApps/$($connect.id)"
            if ((Get-AppVersion $connect) -gt $connectMsi.Version) { throw "$($connect.displayName) in Intune is already at version $(Get-AppVersion $connect). Copy the command from Device setup again: it names the version that your Toolbelt Connect runs now." }
        }
        $now[$kind] = $connect
        $tokens[$kind] = if ($EnrollmentToken -and $kind -eq $DeviceClass) { $EnrollmentToken }
        elseif ("$($connect.installCommandLine)" -cmatch ' ENROLLMENTTOKEN=(tbc1_[A-Za-z0-9_-]+)') { $Matches[1] }
        else { throw "new devices need an enrollment token, and $(Get-Name $kind) has none. Make one on the page Device setup in your console, which puts it in the command, and run that." }
    }
    foreach ($kind in $kinds) {
        $now[$kind] = Publish-App $now[$kind] $connectMsi @{
            Key = Get-Key $kind; Name = Get-Name $kind; Text = "Remote support by SoulBit, from $console"; Link = 'https://soulbit.app/toolbelt-connect/'
            Options = " ENROLLMENTTOKEN=$($tokens[$kind])"; Path = '%ProgramFiles%\SoulBit\Toolbelt Connect'; File = 'SoulBit.ToolbeltConnect.Agent.exe'
        }
        if ($toolbelt) { Set-Dependency $now[$kind] $toolbelt }
    }

    Write-Step '6. The settings'
    $settings = @{}
    $before = @{}
    foreach ($kind in $kinds) {
        $before[$kind] = Select-Own $profiles 'description' (Get-Key $kind)
        $settings[$kind] = Publish-Profile $before[$kind] $kind $keys
    }

    # Last, so no device gets the app before everything it needs is there.
    Write-Step '7. Who gets it'
    foreach ($kind in $kinds) {
        if (-not $before[$kind]) { Copy-Group $now[$kind] $settings[$kind] }
        if ($kind -eq $DeviceClass -and $to) {
            Add-Group $settings[$kind] 'deviceManagement/deviceConfigurations' $to
            Add-Group $now[$kind] 'deviceAppManagement/mobileApps' $to
            continue
        }
        Write-Note "$($now[$kind].displayName): keeps the groups it has"
        # Somebody can have taken them away to switch Toolbelt Connect off, so the script only says it.
        if ($before[$kind] -and (Get-Assignment $now[$kind] 'deviceAppManagement/mobileApps') -and -not (Get-Assignment $before[$kind] 'deviceManagement/deviceConfigurations')) {
            Write-Attention "$($before[$kind].displayName) has no group, and without it that app does nothing on a device. Give it the same groups in Intune: Devices > Configuration."
        }
    }

    if ($WhatIfPreference) { Write-Step 'Nothing was changed. Run the command without -WhatIf to do it' }
    else {
        Write-Step 'Done'
        Write-Note 'Synchronize a test device and restart it: Settings > Accounts > Access work or school > Info > Sync.'
        Write-Note "Then follow it in your console: $console/setup"
    }
}
catch {
    $failed = $true
    Write-Host "`nStopped: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'What was done before this stays. Solve it and run the same command again: it goes on where it stopped.'
}
finally {
    if (Get-Command Disconnect-MgGraph -ErrorAction Ignore) { $null = Disconnect-MgGraph -ErrorAction Ignore }
}
if ($failed) { exit 1 }
