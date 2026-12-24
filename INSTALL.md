# Installing SoulBit Toolbelt Connect in your own Azure

For the administrator who installs Toolbelt Connect. Everything runs in your subscription and your Entra tenant; SoulBit
gets no access to it. One installation is called a **stamp** and lives in one resource group.

| Step | Who | Working time |
| --- | --- | --- |
| [1. Prepare Entra ID](#1-prepare-entra-id) | Entra administrator | 10 minutes |
| [2. Install from the Azure portal](#2-install-from-the-azure-portal) | Azure administrator | 10 minutes, then wait for the deployment |
| [3. Finish](#3-finish) | Entra administrator | 5 minutes |
| [4. Open the console and load the licence](#4-open-the-console-and-load-the-licence) | Toolbelt Connect Admin | 5 minutes |
| [5. The first device](#5-the-first-device) | Intune administrator | 30 minutes |

## Before you start

**From SoulBit** you get a delivery with:

- the installer for the devices, `ToolbeltConnect-<version>-x64.msi`, with its checksum file `.sha256`;
- the policy templates `ToolbeltConnect.admx`, `ToolbeltConnectRemote.admx` and their `.adml` files;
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

The script `connect-setup.sh` makes four groups and two app registrations, and registers the resource providers. It makes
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

Add `--resource-group <name>` if yours is not `rg-tbc-<stamp>`. The script puts the console's address in its app
registration and gives the installation the Microsoft Graph permission `DeviceManagementManagedDevices.Read.All`. The
installation needs that one to check that a device that enrolls is managed by your Intune.

`--intune-details` also gives the optional permissions behind the Intune tab of a device. All of them only read:

| Permission | For |
| --- | --- |
| `Device.Read.All` | The device in Entra ID |
| `DeviceManagementServiceConfig.Read.All` | Autopilot |
| `DeviceManagementConfiguration.Read.All` | Compliance by setting and configuration profiles |
| `BitlockerKey.ReadBasic.All` | Whether a recovery key is stored, never the key |
| `DeviceLocalCredential.ReadBasic.All` | Whether a local administrator password is stored, never the password |

A new permission can take up to a day to work, because the installation keeps its current token until it runs out.

## 4. Open the console and load the licence

1. Open the address that step 3 printed, from one of the networks you allowed, and sign in as a member of the Admins group.
   After being added to a group, sign out and in again.
2. **Licence** page > **Load a licence file**: choose the file from SoulBit. The page then shows until when it is valid.

## 5. The first device

Start with a group that holds one or two test devices. They run Windows 10 22H2 or Windows 11, are joined to Entra ID and
managed by Intune.

1. Console > **Licence** > **Device setup** > **Show command key**, and **New enrollment token**. The token is shown once;
   choose a period that covers your rollout.
2. **Endpoint Toolbelt**, which Toolbelt Connect needs on the device: Intune admin center > Apps > Windows > Add, with the
   MSI that SoulBit names for this version. Required, for the test group.
3. **Toolbelt Connect:** the MSI from the delivery as a Win32 app, with Endpoint Toolbelt as its dependency. The version of
   the MSI must be the version the console shows.
   - Install command: `msiexec /i ToolbeltConnect-<version>-x64.msi /qn ENROLLMENTTOKEN=<token>`
   - Detection: the MSI's product code, with its product version or later.
   - Assignment: Required, for the test group.
4. **Policy:** Devices > Configuration > **Import ADMX**: upload both `.admx` files with their `.adml`. Then make a profile
   from **Imported Administrative templates**, under SoulBit > Toolbelt Connect, for the same group:
   - Enabled;
   - Stamp URL: the console's address;
   - Command keys: the key of step 5.1;
   - Consent: `Ask`;
   - Remote control: `Attended`.
5. **Let Toolbelt Connect use Endpoint Toolbelt:** Devices > Scripts and remediations > **Platform scripts** > Add, with this
   script; run it as the system, in 64-bit PowerShell:

   ```powershell
   $key = 'HKLM:\SOFTWARE\Policies\EndpointToolbelt'
   if (-not (Test-Path $key)) { New-Item -Path $key | Out-Null }
   New-ItemProperty -Path $key -Name TrustedServiceCaller -Value 'ToolbeltConnectBroker' -PropertyType String -Force | Out-Null
   ```

6. Synchronize the device and restart it. It appears in the console within about 15 minutes after the app and the policy
   have arrived.
7. **Check:** open the device in the console, run **Check health**, then start a remote-control session. The user is asked
   first. End the session and find both in the audit.

## Updating

1. Read the release notes of the new version.
2. Do step 2 again with the same subscription, resource group, stamp name and values. `connect-setup.sh prepare` prints
   most of them again. The setup step brings the database up to date and keeps your data. The console is away for a moment
   while the new version starts.
3. Replace the MSI in the Intune app with that of the new version and update its detection. The new version installs over
   the old one: **never let Intune uninstall the old version first**, because an uninstall removes the device's identity.

## Removing

1. Intune: change the assignment of Toolbelt Connect to **Uninstall**, and wait until the devices have done it. Remove its
   policy and the platform script afterwards.
2. Save what you must keep, such as the audit and recordings. Then delete the resource group.
3. Entra ID: delete the two app registrations and the four groups. The permissions of step 3 go with the resource group.

The Key Vault stays behind for 90 days as a deleted vault, because purge protection is on. That costs nothing, but a new
installation in those days needs another stamp name or another name for the resource group.

## When something goes wrong

| What you see | What to do |
| --- | --- |
| The script stops | Its last message says why. Solve that and run the same command again |
| The deployment fails at `setup-tbc-<stamp>` | Open that resource's logs. A policy against shared keys on storage accounts stops it before it starts |
| The deployment fails at the SQL server with `ProvisioningDisabled` | Your subscription may not create SQL servers in that region. Fill in another **Database region** and deploy again, or ask Microsoft to lift it |
| The deployment fails with `ManagedEnvironmentCapacityHeavyUsageError` | Azure has no room for new Container Apps in that region at the moment. Try again later, or delete the resource group and start again in a new one in another region |
| The console's sign-in says that the redirect address does not match | Run step 3 |
| Sign-in says that you have no access | You are in none of the three role groups, or have to sign out and in again |
| The console answers 403 | Your network is not in the list of step 2 |
| The console says there is no valid licence | Load the licence file; it must be for this tenant and stamp |
| A device does not appear | On the device: Event Viewer, log **Toolbelt Connect**, events 2004 and 2005. In the console: **Licence** > **Device setup** lists refused devices with the reason |

Questions: https://soulbit.app.
