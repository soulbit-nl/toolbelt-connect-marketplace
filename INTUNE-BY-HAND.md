# Toolbelt Connect in Intune by hand

`connect-intune.ps1` does all of this with one command: see step 5 of [INSTALL.md](INSTALL.md#5-the-first-device). Use this
page when you want to make everything yourself, or to change a setting that the script leaves alone.

You need the role **Intune Administrator**, the folder of SoulBit's delivery, and the console's page **Device setup**
(**Licence** > **Open Device setup**). That page has the values to copy, under **What goes into Intune** > **By hand, without
the script**, and follows the first device as it comes in. Start with the test devices of
[INSTALL.md](INSTALL.md#5-the-first-device), step 5.1; below, *the group* is `Toolbelt Connect <stamp> Test devices`.

## 1. The installers as packages

Intune takes a Windows app as an `.intunewin` file. Put each installer in a folder of its own and make that file of both with
Microsoft's [Win32 Content Prep Tool](https://learn.microsoft.com/en-us/intune/app-management/deployment/create-win32-package):
`EndpointToolbelt-<version>-x64.msi` and `ToolbeltConnect-<version>-x64.msi`. The version of Toolbelt Connect must be the one
that Device setup names.

## 2. Endpoint Toolbelt

Toolbelt Connect works through Endpoint Toolbelt and does not install without it. Intune admin center > **Apps** > **All
Apps** > **Create** > **Windows app (Win32)**, with these values; leave the rest as it is:

| Page | Value |
| --- | --- |
| App information | The `.intunewin` of Endpoint Toolbelt; publisher SoulBit |
| Program | Install command `msiexec /i "EndpointToolbelt-<version>-x64.msi" /qn /norestart`; install behavior **System**; device restart behavior **No specific action** |
| Requirements | x64, and Windows 10 1809 as the oldest Windows |
| Detection rules | Manually, type **File**: path `%ProgramFiles%\SoulBit\Endpoint Toolbelt`, file `EndpointToolbelt.Service.exe`, by its version: this one or later |
| Assignments | None: Toolbelt Connect brings it along |

## 3. Toolbelt Connect

1. Device setup > **New enrollment token**: choose a period that covers your rollout. The token is shown once, and stands in
   the **Install command** until you leave the page.
2. Make a second Windows app (Win32), with the same values except these:

| Page | Value |
| --- | --- |
| App information | The `.intunewin` of Toolbelt Connect |
| Program | **Install command**: copy it from Device setup |
| Detection rules | Path `%ProgramFiles%\SoulBit\Toolbelt Connect`, file `SoulBit.ToolbeltConnect.Agent.exe` |
| Dependencies | Endpoint Toolbelt, **Automatically install**: Yes |
| Assignments | **Required**, for the group |

## 4. The settings

1. **Devices** > **Configuration** > **Import ADMX** > **Import**: `ToolbeltConnect.admx` with `ToolbeltConnect.adml`.
2. **Devices** > **Configuration** > **Create** > **New policy**: platform **Windows 10 and later**, profile type
   **Templates** > **Imported Administrative templates**. Under SoulBit > Toolbelt Connect:

| Setting | Value |
| --- | --- |
| Turn on Toolbelt Connect | Enabled |
| Stamp address | Enabled; copy it from Device setup |
| Command signing keys | Enabled; copy it from Device setup. Two keys: each on a line of its own |
| Let Toolbelt Connect use Endpoint Toolbelt | Enabled |

3. Assign the profile to the group. Without another setting, a device asks its user before a technician changes something,
   looks at files or takes over the screen.

Then go on with steps 5 and 6 of [INSTALL.md](INSTALL.md#5-the-first-device): synchronize the test device, and check.

## Other settings

Every other setting has its explanation in the profile itself. Also with the script you make such a profile by hand: import
the templates as above, and set in it only what you want to change. For remote control, import `ToolbeltConnectRemote.admx`
with its `.adml` as well, after the first one. Shared PCs and devices without a user: set **Device class** for their group,
and choose the same kind when you make their token.

## A new version

Replace the package of the app in Intune with that of the new version, and change the version in its install command and its
detection rule. The new version installs over the old one: **never let Intune uninstall the old version first**, because an
uninstall removes the device's identity.

## From here to the script

The script makes an app and a profile of its own, and stops when the group already gets Toolbelt Connect from another app. So
delete your own app and profile first; do not assign **Uninstall**, because the devices then lose their identity. Wait until the
devices have synchronized, which takes a day at most when they are on, and then run the command of Device setup. Until the new
settings arrive, Toolbelt Connect is off on those devices. Your app of Endpoint Toolbelt stays: the script uses it.
