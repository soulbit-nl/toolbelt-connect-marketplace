# Installing SoulBit Toolbelt Connect in your own Azure

For the administrator who installs Toolbelt Connect. Everything runs in your subscription and your Entra tenant; SoulBit
gets no access to it. One installation is called a **stamp** and lives in one resource group.

| Step | Who | Working time |
| --- | --- | --- |
| [1. Prepare Entra ID](#1-prepare-entra-id) | Entra administrator | 10 minutes |
| [2. Install from the Azure portal](#2-install-from-the-azure-portal) | Azure administrator | 10 minutes, then wait for the deployment |
| [3. Finish](#3-finish) | Entra administrator | 5 minutes |
| [4. Open the console and load the licence](#4-open-the-console-and-load-the-licence) | Toolbelt Connect Admin | 5 minutes |
| [5. The first device](#5-the-first-device) | Intune administrator | 15 minutes, then wait for the device |

## Before you start

**From SoulBit** you get a delivery, one folder with:

- the installers for the devices, `ToolbeltConnect-<version>-x64.msi` and `EndpointToolbelt-<version>-x64.msi`, each with its
  checksum file `.sha256`;
- the script `connect-intune.ps1`, which puts them in your Intune in step 5, and `connect-link.ps1`, with which
  [your own tool](#open-a-device-from-your-own-tool) can open a device in Toolbelt Connect;
- the policy templates `ToolbeltConnect.admx` and `ToolbeltConnectRemote.admx` with their `.adml` files, for other settings
  than the script makes;
- the licence file, once you have sent SoulBit your **tenant ID** and the **stamp name** you chose. The file works for that
  tenant and that stamp only. Without it the console shows devices but changes nothing, and no device can enroll.

**Choose a stamp name:** 3 to 12 lower-case letters and digits, for example `soulbit`. It becomes part of every name and
cannot be changed later. This guide writes it as `<stamp>`.

**Licences:** Microsoft Entra ID P1 or P2 (the roles go to groups) and Microsoft Intune.

**Rights:**

- Steps 1 and 3: **Global Administrator** in Entra ID, because step 3 gives an application a Microsoft Graph permission.
- Step 1 also registers resource providers, which needs Contributor or Owner on the subscription. If somebody else has
  that right, they first register the providers listed below; the script then only checks them, and Reader is enough.
- Step 2: **Owner** on the resource group, or Contributor plus Role Based Access Control Administrator, because the
  template gives the installation's own identities their roles.
- Step 5: **Intune Administrator**. The script works in Intune through Microsoft's own app *Microsoft Graph Command Line
  Tools*, under your sign-in and with no more rights than you have. The first time, that app needs an approval for
  `DeviceManagementApps.ReadWrite.All`, `DeviceManagementConfiguration.ReadWrite.All` and `GroupMember.Read.All`, which a
  **Cloud Application Administrator** or Global Administrator can give
  ([Microsoft](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/grant-admin-consent)). If that is somebody
  else, they run the command of step 5 once with `-WhatIf` behind it, which changes nothing in Intune, and tick **Consent on
  behalf of your organization**.

**Resource providers:** `Microsoft.App`, `Microsoft.ContainerInstance`, `Microsoft.ContainerRegistry`, `Microsoft.Insights`,
`Microsoft.KeyVault`, `Microsoft.ManagedIdentity`, `Microsoft.OperationalInsights`, `Microsoft.Sql`, `Microsoft.Storage`.

**Azure Policy.** Check whether your organization denies one of these; an exemption for the resource group is then needed
before step 2:

- *Storage accounts with shared keys.* The installation's own storage account has them off, but Azure runs the setup step
  of the template with a temporary storage account that needs them
  ([Microsoft](https://learn.microsoft.com/en-us/azure/azure-resource-manager/templates/deployment-script-template)).
  Azure removes that account after the step.
- *Public network access* on Key Vault, Azure SQL, storage or the container registry. This template builds them with a
  public endpoint: Key Vault, storage and the registry accept only Entra ID sign-in, and so does SQL. If you need private
  endpoints, ask SoulBit before you install.
- *Regions, resource types or required tags* outside what you allow.

**Network of the devices.** Devices call the console's address on port 443, with WebSockets. Leave that address out of TLS
inspection: each device proves who it is with a certificate of its own, which inspection removes.

**Costs.** Microsoft bills the resources to your subscription. An estimate at West Europe list prices, without tax: about
75 euros a month with database tier S1, about 115 with S2. The tier can be changed later without a new installation.

## 1. Prepare Entra ID

The script `connect-setup.sh` makes five groups and two app registrations, and registers the resource providers. It makes
no password or secret, and running it again changes nothing that is already there.

1. Azure portal, signed in with the account above > **Cloud Shell** > **Bash**. If it asks: no storage account is
   required. **Manage files** > **Upload**: `connect-setup.sh`.
2. Paste, with your own values. The tenant ID is in the Entra admin center under Overview.

   ```bash
   bash connect-setup.sh prepare --tenant <tenant-id> --subscription '<subscription>' --stamp <stamp>
   ```

3. Keep the lines it prints at the end: they are the answers for step 2. They are IDs, not secrets.
4. Entra admin center > **Groups**: add your people. The groups start empty.

   | Group | What its members may do |
   | --- | --- |
   | `Toolbelt Connect <stamp> Viewers` | See devices and the audit |
   | `Toolbelt Connect <stamp> Operators` | Also run actions and remote control |
   | `Toolbelt Connect <stamp> Admins` | Also manage enrollment, the licence and recordings. **Add at least one person now** |
   | `Toolbelt Connect <stamp> SQL admins` | Administer the database server; nobody needs this for daily use |
   | `Toolbelt Connect <stamp> Test devices` | For devices, not people: they get Toolbelt Connect first, in step 5 |

   Add people as direct members: Entra ID does not pass an app role on to a group inside a group.
5. **Conditional Access:** add the two apps, `Toolbelt Connect API (<stamp>)` and `Toolbelt Connect console (<stamp>)`, to
   the policies you use for administrators, for example phishing-resistant MFA and a compliant device.

## 2. Install from the Azure portal

1. Open the **Deploy to Azure** link in the [README](README.md).
2. Choose the subscription and make a new resource group, by preference `rg-tbc-<stamp>`. Use a resource group with nothing
   else in it.
3. Fill in the values of step 1. Then:
   - **Networks that may use the console:** the public addresses of your offices or VPN, for example `203.0.113.0/24`.
     Everybody else is refused. Devices are not limited by it. If your people reach the internet through a proxy or a
     cloud service, use the address they come out with.
   - **Database tier:** Standard S1 is the default. Choose S2 for a large number of devices. The number of devices per tier
     is an estimate, not a measurement: watch the DTU percentage of the database in Azure Monitor during the first weeks.
   - **Database region:** leave it empty. Only when Azure does not let your subscription create SQL servers in the region you
     chose, fill in another region for the database.
   - **Recordings:** how many days they are kept, and whether sessions with the user present are recorded too.
   - **AI assistant:** off by default, and Toolbelt Connect works fully without it. When on, it uses your own AI model and key, and
     reads only what the signed-in person may see.
4. **Review + create**. Wait until the deployment says it is complete.
5. On the resource group, make a budget with an alert (Cost Management > Budgets).

## 3. Finish

In Cloud Shell, as in step 1:

```bash
bash connect-setup.sh finish --tenant <tenant-id> --subscription '<subscription>' --stamp <stamp>
```

Add `--resource-group <name>` if yours is not `rg-tbc-<stamp>`. The script gives the installation the Microsoft Graph
permission `DeviceManagementManagedDevices.Read.All`, waits two minutes until that permission is known everywhere, and then
puts the console's address in its app registration, so people can sign in. The installation needs the permission to check
that a device that enrolls is managed by your Intune.

`--intune-details` also gives the optional permissions behind the Intune tab of a device. All of them only read:

| Permission | For |
| --- | --- |
| `Device.Read.All` | The device in Entra ID |
| `DeviceManagementServiceConfig.Read.All` | Autopilot |
| `DeviceManagementConfiguration.Read.All` | Compliance by setting and configuration profiles |
| `BitlockerKey.ReadBasic.All` | Whether a recovery key is stored, never the key |
| `DeviceLocalCredential.ReadBasic.All` | Whether a local administrator password is stored, never the password |

Decide on `--intune-details` before the first person signs in to the console. From then on the installation reads your Intune,
and Azure keeps the access it has at that moment for up to a day: a permission you give later can take that long to work.

## 4. Open the console and load the licence

1. Open the address that step 3 printed, from one of the networks you allowed, and sign in as a member of the Admins group.
   After being added to a group, sign out and in again.
2. **Licence** page > **Load a licence file**: choose the file from SoulBit. The page then shows until when it is valid.
3. **Licence** page > **Open Device setup**. **Is everything ready?** checks every step a new device needs. **Licence** and
   **Intune** must say *Ready* before you go on; anything else says what to do.

## 5. The first device

The script `connect-intune.ps1` puts everything in your Intune with one command: Toolbelt Connect and Endpoint Toolbelt as
apps, their settings, and which group gets them. It works under your own sign-in, stops before it changes anything when
you sign in to another tenant, removes nothing, and can run again at any time. Would you rather make everything yourself?
[INTUNE-BY-HAND.md](INTUNE-BY-HAND.md) has the same steps for the Intune admin center.

1. **Choose one or two test devices.** They run Windows 10 22H2 or Windows 11, are joined to Entra ID and managed by Intune.
   Entra admin center > **Groups** > `Toolbelt Connect <stamp> Test devices` > **Members**: add the devices themselves, not
   their users.
2. **Make an enrollment token.** Console > **Licence** > **Open Device setup** > **New enrollment token**: choose a period that
   covers your rollout. The token is shown once, and stands in the command of the next step until you leave the page.
3. **Copy the command.** Lower on the same page, under **What goes into Intune**: **Command for Intune**. It starts with
   `powershell -ExecutionPolicy Bypass -File .\connect-intune.ps1`, followed by your address, your tenant, your keys and the
   token. Run nothing that starts in another way.
4. **Run it** on your own Windows PC. Put the delivery in a folder, open that folder in File Explorer, type `powershell` in the
   address bar and press Enter. Paste the command and press Enter. The first time it asks to install Microsoft's module
   `Microsoft.Graph.Authentication` for your account, and then it asks you to sign in. It says what it does at every step and
   ends with *Done*. When it stops, its last lines say why: solve that and run the same command again.
5. **Synchronize the test device** (Settings > Accounts > Access work or school > Info > **Sync**) and restart it. It enrolls
   within about 15 minutes after the app and the settings have arrived; the step **Devices** on Device setup then says *Ready*.
6. **Check.** Within minutes the step **Commands** says *Ready* too: the device answered its first command, which its user
   does not notice. **Test it now** beside that step asks the device at once. Then open the device, run **Check health** and
   start a remote-control session: the user is asked first. End the session and find both in the audit.

**The next devices.** Run the command again with the next group behind it, for example `-Group "All Windows laptops"`. That
group joins the ones that are there. When the token has run out, make a new one first: the command on Device setup then has it.

**Shared PCs, and devices without a user.** Choose that kind of device when you make the token. The command then makes an app
and settings of their own for the group you name in it, because such a device does not ask its user first.

**No scripts on your PC?** An organization can allow signed scripts only, or limit PowerShell with App Control. Use Cloud
Shell instead: Azure portal > **Cloud Shell** > **PowerShell**, then **Manage files** > **Upload** the script, the installers
and their `.sha256` files. Run the same command from the script's name on: `./connect-intune.ps1 -Address ...`. It signs in
with a code, which your Conditional Access must allow.

## Open a device from your own tool

Does your management tool, service desk or asset list show the same devices? A link there opens the device in Toolbelt
Connect, ready for remote control: the first click is the link, the second is **Start remote control**. People sign in as
always and need a role, and nothing starts by itself. When no session can start, for example because the device is offline,
the link opens the page of the device.

| Your tool can | Do this |
| --- | --- |
| Make a link from a field of the device | Console > **Organization** > **Links from your own tools**: copy the link by serial number, and put your tool's field for the serial number behind it |
| Run a script on the devices | Let it run `connect-link.ps1` from the delivery, after step 5 has put the settings there. It prints the link of that device and nothing else: keep that in a field. For a tool that fills its fields from the registry of the device, add `-RegistryKey` and `-RegistryValue` with the key and the value that it reads |
| Read a list | Console > **Devices** > **Export**: the last two columns are the serial number and the link of each device |

`connect-link.ps1` takes the address of your console from the settings on the device. Do your people open the console at
another address than the devices use? Give that one with `-Address`. With `-DevicePage` the link opens the page of the device.

## Updating

1. Read the release notes of the new version.
2. Do step 2 again with the same subscription, resource group, stamp name and values. `connect-setup.sh prepare` prints
   most of them again. The setup step brings the database up to date and keeps your data. The console is away for a moment
   while the new version starts.
3. Copy the **Command for Intune** on Device setup again, now without a token, and run it in the folder of SoulBit's
   delivery of the new version. Every app that the script made in Intune, also those for shared PCs and for devices without
   a user, gets the new installer and keeps its groups and its token. The new version installs over the old one: **never let
   Intune uninstall the old version first**, because an uninstall removes the device's identity.

## Removing

1. Intune: change the assignment of the app `Toolbelt Connect (<stamp>)` to **Uninstall**, and wait until the devices have
   done it. Then delete that app and the profile `Toolbelt Connect (<stamp>) settings`. Endpoint Toolbelt also works without
   Toolbelt Connect: remove it the same way if you do not use it.
2. Save what you must keep, such as the audit and recordings. Then delete the resource group.
3. Entra ID: delete the two app registrations and the five groups. The permissions of step 3 go with the resource group.

The Key Vault stays behind for 90 days as a deleted vault, because purge protection is on. That costs nothing, but a new
installation in those days needs another stamp name or another name for the resource group.

## When something goes wrong

| What you see | What to do |
| --- | --- |
| A script stops | Its last message says why. Solve that and run the same command again |
| Windows does not run `connect-intune.ps1` | Your organization allows signed scripts only, or App Control limits PowerShell. Use Cloud Shell, under [step 5](#5-the-first-device) |
| `connect-intune.ps1` gets *Need admin approval* at the sign-in | Nobody approved Microsoft's app yet: **Rights**, step 5 |
| The deployment fails at `setup-tbc-<stamp>` | Open that resource's logs. A policy against shared keys on storage accounts stops it before it starts |
| The deployment fails at the SQL server with `ProvisioningDisabled` | Your subscription may not create SQL servers in that region. Fill in another **Database region** and deploy again, or ask Microsoft to lift it |
| The deployment fails with `ManagedEnvironmentCapacityHeavyUsageError` | Azure has no room for new Container Apps in that region at the moment. Try again later, or delete the resource group and start again in a new one in another region |
| The console's sign-in says that the redirect address does not match | Run step 3 |
| Sign-in says that you have no access | You are in none of the three role groups, or have to sign out and in again |
| The console answers 403 | Your network is not in the list of step 2 |
| The console says there is no valid licence | Load the licence file; it must be for this tenant and stamp |
| A device does not appear, or does not answer | **Licence** > **Open Device setup**: **Is everything ready?** names the step that is missing, and the page lists each device that was refused or does not answer, with the reason. On the device itself: Event Viewer, log **Toolbelt Connect**, events 2004 and 2005 |
| Device setup says that Toolbelt Connect may not read Intune | Run step 3 if you did not. If you did, wait: Azure can keep the old access for up to a day, and it is tried every 5 minutes |

Questions: https://soulbit.app.
