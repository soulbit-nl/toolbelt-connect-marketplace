# SoulBit Toolbelt Connect: Azure installation

This repository holds the Azure template that installs **SoulBit Toolbelt Connect** in your own
Azure subscription: the service desk console, the API and the device hub, with their database,
storage and keys. Everything runs in your subscription and your Entra tenant. The source code of
Toolbelt Connect is not in this repository; it holds only the template and the release it installs.

[![Deploy to Azure](https://aka.ms/deploytoazurebutton)](https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2Fsoulbit-nl%2Ftoolbelt-connect-marketplace%2Fmain%2FmainTemplate.json/createUIDefinitionUri/https%3A%2F%2Fraw.githubusercontent.com%2Fsoulbit-nl%2Ftoolbelt-connect-marketplace%2Fmain%2FcreateUiDefinition.json)

| File | What |
| --- | --- |
| `mainTemplate.json` | The ARM template: every resource of one installation |
| `createUiDefinition.json` | The questions the Azure portal asks |
| `release.json` | The Toolbelt Connect version and container image (by digest) the template installs |

## What gets installed

One resource group holds one installation:

- a Log Analytics workspace, for the audit records and diagnostics;
- a Key Vault (Premium) with two non-exportable HSM keys: one signs every command sent to a
  device, the other issues the device certificates;
- a storage account for packages and file transfers (no shared keys, files removed after 14 days);
- an Azure SQL database with Entra authentication only;
- a container registry and a Container App that runs the console and the API;
- a short-lived setup step (an Azure CLI container) that prepares the database and copies the
  release image into your own registry, then is removed.

The container image is `ghcr.io/soulbit-nl/toolbelt-connect`, pinned by digest in `release.json`.

## Before you deploy

1. Two app registrations in your tenant (single tenant): one for the API, with the app roles
   `Viewer`, `Operator` and `Admin` and a delegated scope `access_as_user`, and one for the
   console (single-page application) with permission on that scope.
2. An Entra group that administers the SQL server.
3. An account with Owner, or Contributor plus Role Based Access Control Administrator, on the
   target resource group: the template assigns the roles of the installation itself.

The portal asks for the IDs of these, the networks that may open the console, and the database tier.

## Costs

The resources run in your subscription and are billed by Microsoft to you. Toolbelt Connect itself
needs a licence file from SoulBit, see https://soulbit.app.

## Support

Questions and issues: https://soulbit.app.
