#!/usr/bin/env bash
# The Microsoft Entra side of an installation of SoulBit Toolbelt Connect in your own tenant (C383), for Azure Cloud
# Shell (Bash). INSTALL.md says when to run it. Two commands:
#
#   bash connect-setup.sh prepare --tenant <tenant-id> --subscription <name-or-id> --stamp <name>
#     before the installation: registers the resource providers of the subscription, makes five groups and the two app
#     registrations (API and console), and prints the values the Azure portal asks for.
#
#   bash connect-setup.sh finish --tenant <tenant-id> --subscription <name-or-id> --stamp <name>
#                                [--resource-group <name>] [--intune-details]
#     after the installation: gives the installation read access to Intune devices and puts the console's real address
#     in its app registration, so people can sign in.
#
# Repeatable: it looks everything up first, keeps what exists and adds only what is missing. It makes no password,
# secret or certificate, gives nobody an Entra directory role, puts nobody in a group and sends nothing to SoulBit.
set -euo pipefail
shopt -s inherit_errexit

COMMAND="" TENANT="" SUBSCRIPTION="" STAMP="" RESOURCE_GROUP="" INTUNE_DETAILS=false

usage() {
    cat >&2 <<'EOF'
Usage: connect-setup.sh prepare --tenant <tenant-id> --subscription <name-or-id> --stamp <name>
       connect-setup.sh finish  --tenant <tenant-id> --subscription <name-or-id> --stamp <name>
                                [--resource-group <name>] [--intune-details]

  --tenant          your tenant's ID (Entra admin center > Overview > Tenant ID); the script stops
                    before it changes anything when you are signed in to another tenant
  --subscription    the Azure subscription of the installation, by name or ID
  --stamp           the short name of the installation: 3 to 12 lower-case letters and digits
  --resource-group  the installation's resource group (default rg-tbc-<stamp>)
  --intune-details  also give the optional read-only permissions behind the Intune tab of a device:
                    the Entra device, Autopilot, configuration profiles, and whether a BitLocker key
                    and a local administrator password are stored (never the key or the password)
EOF
}

fail() { echo "Error: $*" >&2; exit 2; }
step() { printf '\n==> %s\n' "$*" >&2; }
note() { printf '    %s\n' "$*" >&2; }

case "${1:-}" in
    prepare|finish) COMMAND="$1"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage; exit 2 ;;
esac
while [ $# -gt 0 ]; do
    case "$1" in
        --tenant|--subscription|--stamp|--resource-group)
            [ $# -ge 2 ] || fail "$1 needs a value."
            case "$1" in
                --tenant) TENANT="${2,,}" ;;
                --subscription) SUBSCRIPTION="$2" ;;
                --stamp) STAMP="$2" ;;
                --resource-group) RESOURCE_GROUP="$2" ;;
            esac
            shift 2 ;;
        --intune-details) INTUNE_DETAILS=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown argument: $1" >&2; usage; exit 2 ;;
    esac
done
[[ "$TENANT" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] || fail "--tenant must be your tenant's ID (a GUID)."
[ -n "$SUBSCRIPTION" ] || fail "--subscription must name the subscription of the installation."
[[ "$STAMP" =~ ^[a-z0-9]{3,12}$ ]] || fail "--stamp must be 3 to 12 lower-case letters and digits."
if [ "$COMMAND" = prepare ]; then
    [ -z "$RESOURCE_GROUP" ] && [ "$INTUNE_DETAILS" = false ] || fail "--resource-group and --intune-details belong to finish."
fi
RESOURCE_GROUP="${RESOURCE_GROUP:-rg-tbc-$STAMP}"
command -v az >/dev/null || fail "the Azure CLI (az) is not available; run this in Azure Cloud Shell (Bash)."

GRAPH="https://graph.microsoft.com/v1.0"
API_NAME="Toolbelt Connect API ($STAMP)"
CONSOLE_NAME="Toolbelt Connect console ($STAMP)"
PLACEHOLDER="https://localhost/"

WORK=$(mktemp -d)
finished=false
at_exit() {
    rm -rf "$WORK"
    if [ "$finished" = false ]; then
        echo "Stopped before the end. Solve what the last message says and run the same command again: it keeps what exists." >&2
    fi
}
trap at_exit EXIT

# A random version 4 GUID for the scope and the app roles.
new_guid() {
    local h; h=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
    printf '%s-%s-4%s-a%s-%s\n' "${h:0:8}" "${h:8:4}" "${h:13:3}" "${h:17:3}" "${h:20:12}"
}
# Entra shows a new object everywhere within seconds to minutes, so a call that uses one is tried again for two
# minutes. A missing right does not come by waiting: that stops at once.
retry() {
    local tries=0 out
    until out=$("$@" 2>"$WORK/error"); do
        cat "$WORK/error" >&2
        if grep -qiE 'Authorization_RequestDenied|AuthorizationFailed|Insufficient privileges' "$WORK/error"; then
            fail "your account may not do this; INSTALL.md names the roles you need."
        fi
        tries=$((tries + 1))
        [ "$tries" -lt 12 ] || fail "this still failed after two minutes."
        note "trying again in 10 seconds"
        sleep 10
    done
    if [ -n "$out" ]; then printf '%s\n' "$out"; fi
}
graph_write() { # method, path, JSON file
    retry az rest --method "$1" --url "$GRAPH/$2" --headers Content-Type=application/json --body @"$3" -o none
}
# The one object of exactly this name, or nothing. Two of one name stop the script: it does not guess.
only_one() { # what, the lines found
    [ "$(grep -c . <<<"$2" || true)" -le 1 ] || fail "$1 exists more than once in Entra ID. Remove or rename the one that is not of this installation."
    printf '%s\n' "$2"
}

# ---------------------------------------------------------------------------------------------
step "Account and subscription"
az account set --subscription "$SUBSCRIPTION"
SIGNED_IN=$(az account show --query tenantId -o tsv)
[ "${SIGNED_IN,,}" = "$TENANT" ] || fail "you are signed in to tenant $SIGNED_IN, not to $TENANT. Nothing was changed."
note "signed in to tenant $TENANT"

find_app() { # display name -> application (client) ID, or nothing
    local found; found=$(az ad app list --filter "displayName eq '$1'" --query "[].appId" -o tsv)
    only_one "The app registration $1" "$found"
}

prepare() {
    # Microsoft.ContainerInstance runs the template's setup step (a deployment script).
    local providers="Microsoft.App Microsoft.ContainerInstance Microsoft.ContainerRegistry Microsoft.Insights Microsoft.KeyVault Microsoft.ManagedIdentity Microsoft.OperationalInsights Microsoft.Sql Microsoft.Storage"
    local ns state tries missing=""

    step "1. Resource providers of the subscription"
    for ns in $providers; do
        state=$(az provider show --namespace "$ns" --query registrationState -o tsv)
        if [ "$state" != "Registered" ]; then missing="$missing $ns"; fi
    done
    for ns in $missing; do
        az provider register --namespace "$ns" -o none \
            || fail "your account may not register resource providers. Ask an Owner or Contributor of the subscription to register:$missing"
        note "$ns: registering"
    done
    for ns in $missing; do
        tries=0
        while state=$(az provider show --namespace "$ns" --query registrationState -o tsv); [ "$state" != "Registered" ]; do
            tries=$((tries + 1))
            [ "$tries" -lt 60 ] || fail "$ns is not registered after 10 minutes."
            sleep 10
        done
    done
    note "all registered"

    step "2. Groups"
    local viewers operators admins sql
    viewers=$(ensure_group Viewers viewers)
    operators=$(ensure_group Operators operators)
    admins=$(ensure_group Admins admins)
    sql=$(ensure_group "SQL admins" sql-admins)
    # For the first devices (C390): connect-intune.ps1 gives it Toolbelt Connect.
    ensure_group "Test devices" test-devices >/dev/null

    step "3. App registration of the API"
    local api api_object api_sp scope_id uri
    api=$(ensure_app "$API_NAME")
    api_object=$(retry az ad app show --id "$api" --query id -o tsv)
    if [ "$(api_settings "$api")" != "$API_SETTINGS" ]; then
        uri=$(az ad app show --id "$api" --query "identifierUris[0]" -o tsv)
        [ -z "$uri" ] || fail "the app registration $API_NAME exists with other settings than this script makes. Remove it, or choose another --stamp."
        # Version 2.0 tokens, so their audience is the client ID; one scope for administrators' consent; three roles.
        cat > "$WORK/api.json" <<EOF
{
  "identifierUris": ["api://${api}"],
  "api": {
    "requestedAccessTokenVersion": 2,
    "oauth2PermissionScopes": [{
      "id": "$(new_guid)", "value": "access_as_user", "type": "Admin", "isEnabled": true,
      "adminConsentDisplayName": "Use Toolbelt Connect",
      "adminConsentDescription": "Lets the Toolbelt Connect console call its API as the signed-in technician."
    }]
  },
  "appRoles": [
    { "id": "$(new_guid)", "value": "Viewer", "displayName": "Viewer", "description": "Sees devices and the audit; runs no actions.", "allowedMemberTypes": ["User"], "isEnabled": true },
    { "id": "$(new_guid)", "value": "Operator", "displayName": "Operator", "description": "Runs actions and remote control on devices.", "allowedMemberTypes": ["User"], "isEnabled": true },
    { "id": "$(new_guid)", "value": "Admin", "displayName": "Admin", "description": "Manages enrollment, the licence and recordings.", "allowedMemberTypes": ["User"], "isEnabled": true }
  ]
}
EOF
        graph_write patch "applications/$api_object" "$WORK/api.json"
        tries=0
        while [ "$(api_settings "$api")" != "$API_SETTINGS" ]; do
            tries=$((tries + 1))
            [ "$tries" -lt 12 ] || fail "Entra ID does not show the settings of $API_NAME after two minutes."
            sleep 10
        done
        note "scope access_as_user and the roles Viewer, Operator and Admin"
    fi
    api_sp=$(ensure_sp "$api")
    retry az ad sp update --id "$api_sp" --set appRoleAssignmentRequired=true -o none
    assign_role "$api" "$api_sp" "$viewers" Viewer
    assign_role "$api" "$api_sp" "$operators" Operator
    assign_role "$api" "$api_sp" "$admins" Admin

    step "4. App registration of the console"
    local console console_object console_sp redirect grant
    console=$(ensure_app "$CONSOLE_NAME")
    console_object=$(retry az ad app show --id "$console" --query id -o tsv)
    scope_id=$(az ad app show --id "$api" --query "api.oauth2PermissionScopes[?value=='access_as_user'].id | [0]" -o tsv)
    redirect=$(az ad app show --id "$console" --query "spa.redirectUris[0]" -o tsv)
    if [ -z "$redirect" ]; then
        # A public client without a secret. finish replaces the placeholder address.
        cat > "$WORK/console.json" <<EOF
{
  "spa": { "redirectUris": ["${PLACEHOLDER}"] },
  "requiredResourceAccess": [{ "resourceAppId": "${api}", "resourceAccess": [{ "id": "${scope_id}", "type": "Scope" }] }]
}
EOF
        graph_write patch "applications/$console_object" "$WORK/console.json"
        note "single-page application without a secret"
    fi
    console_sp=$(ensure_sp "$console")
    grant=$(az rest --method get --url "$GRAPH/oauth2PermissionGrants?\$filter=clientId%20eq%20'${console_sp}'%20and%20resourceId%20eq%20'${api_sp}'" --query "value[0].id" -o tsv)
    if [ -z "$grant" ]; then
        # The same as "Grant admin consent" in the Entra admin center.
        printf '{ "clientId": "%s", "consentType": "AllPrincipals", "resourceId": "%s", "scope": "access_as_user" }\n' "$console_sp" "$api_sp" > "$WORK/grant.json"
        graph_write post oauth2PermissionGrants "$WORK/grant.json"
        note "the console may call the API for everybody who has a role"
    fi

    uri=$(az ad app show --id "$api" --query "identifierUris[0]" -o tsv)
    [ -n "$uri" ] || fail "$API_NAME has no application ID URI. Remove it and run prepare again."

    finished=true
    step "Done. Fill in these values in the Azure portal; they are IDs, not secrets"
    cat <<EOF
Stamp name: ${STAMP}
API app registration: Application (client) ID: ${api}
API scope: ${uri}/access_as_user
Console app registration: Application (client) ID: ${console}
SQL administrator group: name: $(group_name "SQL admins")
SQL administrator group: object ID: ${sql}
EOF
}

group_name() { printf 'Toolbelt Connect %s %s\n' "$STAMP" "$1"; }
ensure_group() { # last part of the name, last part of the mail nickname -> object ID
    local name id; name=$(group_name "$1")
    id=$(az ad group list --filter "displayName eq '$name'" --query "[].id" -o tsv)
    id=$(only_one "The group $name" "$id")
    if [ -z "$id" ]; then
        id=$(az ad group create --display-name "$name" --mail-nickname "toolbelt-connect-$STAMP-$2" --query id -o tsv)
        note "$name: created, without members"
    else
        note "$name: exists"
    fi
    printf '%s\n' "$id"
}
ensure_app() { # display name -> application (client) ID
    local app; app=$(find_app "$1")
    if [ -z "$app" ]; then
        app=$(az ad app create --display-name "$1" --sign-in-audience AzureADMyOrg --query appId -o tsv)
        note "$1: registered"
    else
        note "$1: exists"
    fi
    printf '%s\n' "$app"
}
ensure_sp() { # application ID -> object ID of its enterprise application
    local sp; sp=$(az ad sp list --filter "appId eq '$1'" --query "[0].id" -o tsv)
    if [ -z "$sp" ]; then sp=$(retry az ad sp create --id "$1" --query id -o tsv); fi
    printf '%s\n' "$sp"
}
# What the API accepts: token version 2, the scope and the three roles. Anything else is not this script's work.
API_SETTINGS="2 access_as_user Admin Operator Viewer"
api_settings() { # application ID -> its settings on one line
    local version scopes roles
    version=$(retry az ad app show --id "$1" --query "api.requestedAccessTokenVersion" -o tsv)
    scopes=$(retry az ad app show --id "$1" --query "api.oauth2PermissionScopes[?isEnabled].value" -o tsv)
    roles=$(retry az ad app show --id "$1" --query "appRoles[?isEnabled].value" -o tsv)
    printf '%s %s %s\n' "$version" "$(sort <<<"$scopes" | paste -sd ' ')" "$(sort <<<"$roles" | paste -sd ' ')"
}
assign_role() { # application ID, its enterprise application, group, role
    local role url found
    role=$(az ad app show --id "$1" --query "appRoles[?value=='$4'].id | [0]" -o tsv)
    url="$GRAPH/servicePrincipals/$2/appRoleAssignedTo"
    found=$(az rest --method get --url "$url?\$top=999" --query "value[?principalId=='$3' && appRoleId=='$role'].id | [0]" -o tsv)
    if [ -z "$found" ]; then
        printf '{ "principalId": "%s", "resourceId": "%s", "appRoleId": "%s" }\n' "$3" "$2" "$role" > "$WORK/role.json"
        graph_write post "servicePrincipals/$2/appRoleAssignedTo" "$WORK/role.json"
        note "role $4 for its group"
    fi
}

finish() {
    step "1. The installation"
    local host console console_object
    host=$(az resource show --resource-group "$RESOURCE_GROUP" --name "ca-tbc-$STAMP" --resource-type Microsoft.App/containerApps \
        --query properties.configuration.ingress.fqdn -o tsv) \
        || fail "no installation $STAMP in the resource group $RESOURCE_GROUP. Name the group with --resource-group, and check that the deployment succeeded."
    [[ "$host" =~ ^[A-Za-z0-9.-]+$ ]] || fail "the installation has no address yet; check that the deployment succeeded."
    local address="https://$host/"
    note "$address"

    # First, because the installation asks Microsoft Graph nothing until somebody signs in to the console, and nobody can
    # before step 3. A permission that comes after its first question can take a day to work (C389).
    step "2. Read access to Intune devices"
    local identity graph_sp permission role found given=false
    identity=$(az identity show --resource-group "$RESOURCE_GROUP" --name "id-tbc-$STAMP-api" --query principalId -o tsv)
    # Microsoft Graph by its application ID, which is the same in every tenant; a name could be somebody else's app.
    graph_sp=$(az ad sp list --filter "appId eq '00000003-0000-0000-c000-000000000000'" --query "[0].id" -o tsv)
    [ -n "$identity" ] && [ -n "$graph_sp" ] || fail "the installation's identity or Microsoft Graph was not found."
    local permissions="DeviceManagementManagedDevices.Read.All"
    if [ "$INTUNE_DETAILS" = true ]; then
        permissions="$permissions Device.Read.All DeviceManagementServiceConfig.Read.All DeviceManagementConfiguration.Read.All BitlockerKey.ReadBasic.All DeviceLocalCredential.ReadBasic.All"
    fi
    for permission in $permissions; do
        role=$(az ad sp show --id "$graph_sp" --query "appRoles[?value=='$permission'].id | [0]" -o tsv)
        [ -n "$role" ] || fail "Microsoft Graph has no permission $permission."
        found=$(az rest --method get --url "$GRAPH/servicePrincipals/$identity/appRoleAssignments?\$top=999" --query "value[?resourceId=='$graph_sp' && appRoleId=='$role'].id | [0]" -o tsv)
        if [ -z "$found" ]; then
            printf '{ "principalId": "%s", "resourceId": "%s", "appRoleId": "%s" }\n' "$identity" "$graph_sp" "$role" > "$WORK/permission.json"
            graph_write post "servicePrincipals/$identity/appRoleAssignments" "$WORK/permission.json"
            given=true
            note "$permission: given"
        else
            note "$permission: exists"
        fi
    done

    step "3. The console's address in its app registration"
    console=$(find_app "$CONSOLE_NAME")
    [ -n "$console" ] || fail "no app registration $CONSOLE_NAME; run prepare first."
    console_object=$(az ad app show --id "$console" --query id -o tsv)
    # The placeholder goes, an address you added yourself (a custom domain) stays.
    local current uri wanted=()
    current=$(az ad app show --id "$console" --query "spa.redirectUris" -o tsv)
    while IFS= read -r uri; do
        [[ -z "$uri" || "$uri" == "$PLACEHOLDER" || "$uri" == "$address" ]] && continue
        [[ "$uri" != *[\"\\]* ]] || fail "the app registration $CONSOLE_NAME has a redirect address this script cannot keep; add $address by hand."
        wanted+=("$uri")
    done <<<"$current"
    wanted+=("$address")
    if [ "$(sort <<<"$current")" != "$(printf '%s\n' "${wanted[@]}" | sort)" ]; then
        { printf '{ "spa": { "redirectUris": ['; printf '"%s"' "${wanted[0]}"; [ "${#wanted[@]}" -eq 1 ] || printf ', "%s"' "${wanted[@]:1}"; printf '] } }\n'; } > "$WORK/redirect.json"
        if [ "$given" = true ]; then
            note "waiting two minutes, so the new permission works from the first sign-in on"
            sleep 120
        fi
        graph_write patch "applications/$console_object" "$WORK/redirect.json"
        note "set"
    else
        note "already set"
        if [ "$given" = true ]; then
            note "a permission given after the first sign-in can take up to a day to work: Azure keeps the access of the installation that long"
        fi
    fi

    finished=true
    step "Done. Open the console from one of the networks you allowed"
    printf 'Console: %s\n' "$address"
}

"$COMMAND"
