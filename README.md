# SoulBit Toolbelt Connect: Azure installation

This repository holds the Azure template that installs **SoulBit Toolbelt Connect** in your own
Azure subscription: the service desk console, the API and the device hub, with their database,
storage and keys. Everything runs in your subscription and your Entra tenant.

**Start with the [installation guide](INSTALL.md)**: one script prepares your tenant, the button below installs Toolbelt Connect, and one
command puts it on your first devices through Intune.

The source code of Toolbelt Connect is not in this repository; it holds only the guide, its scripts, the
template and the release it installs.

[![Deploy to Azure](https://aka.ms/deploytoazurebutton)](https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2Fsoulbit-nl%2Ftoolbelt-connect-marketplace%2Fmain%2FmainTemplate.json/createUIDefinitionUri/https%3A%2F%2Fraw.githubusercontent.com%2Fsoulbit-nl%2Ftoolbelt-connect-marketplace%2Fmain%2FcreateUiDefinition.json)

| File | What |
| --- | --- |
| `INSTALL.md` | The installation guide, from preparing your tenant to the first device, updating and removing |
| `connect-setup.sh` | The script the guide uses in Azure Cloud Shell, before and after the installation |
| `connect-intune.ps1` | The script the guide uses for Intune: both apps, their settings and the first group |
| `INTUNE-BY-HAND.md` | The same steps for who makes the apps and the settings in the Intune admin center |
| `mainTemplate.json` | The ARM template: every resource of one installation |
| `createUiDefinition.json` | The questions the Azure portal asks |
| `release.json` | The Toolbelt Connect version and container image (by digest) the template installs |

## What gets installed

One resource group holds one installation:

- a Log Analytics workspace, for the audit records and diagnostics;
- a Key Vault (Premium) with two non-exportable HSM keys: one signs every command sent to a
  device, the other issues the device certificates;
- a storage account for packages and file transfers (no shared keys, files removed after 14 days);
- an Azure SQL database with Entra authentication only, in another region when you ask for that;
- a container registry and a Container App that runs the console and the API;
- a short-lived setup step (an Azure CLI container) that prepares the database and copies the
  release image into your own registry, then is removed.

The container image is `ghcr.io/soulbit-nl/toolbelt-connect`, pinned by digest in `release.json`.

## Before you deploy

The [installation guide](INSTALL.md) lists the rights, licences and Azure Policy settings to check first. Its script makes
the two app registrations and the five groups, and prints the values the portal asks for.

## Costs

The resources run in your subscription and are billed by Microsoft to you: an estimate is in the guide. Toolbelt Connect itself
needs a licence file from SoulBit, see https://soulbit.app.

## Support

Questions and issues: https://soulbit.app.
