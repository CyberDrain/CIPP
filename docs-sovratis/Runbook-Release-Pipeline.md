# Release pipeline: GitHub Release to Azure

There are **two** ways to ship a version. Pick one per environment:

| | A. GHCR (simple, in use) | B. ACR pipeline (this document) |
|---|---|---|
| Trigger | Publish a GitHub Release (not a pre-release) | Same |
| Workflow | upstream `release-container.yml` builds `ghcr.io/ombiaxodin/sovratis-cipp-sovereign:<version>` and `:latest` | `sovratis-release.yml` builds in **your** ACR |
| Deploy | Manual: web app > Deployment Center (image tag) > Save > Restart, or template `containerImage` | Automatic after approval, with health check and rollback |
| Needs | Public package (or registry credentials on the web app) | OIDC identity, ACR, variables below |
| Azure setup | None | Sections 1 to 3 below |

Path A is what the current environment uses; see [deployment/README.md](../deployment/README.md). **Keep `sovratis-release.yml` disabled** (Actions > workflow > Disable) until path B is configured, otherwise every Release produces a failing run. Both workflows start on the same Release event.

Workflow: [.github/workflows/sovratis-release.yml](../.github/workflows/sovratis-release.yml)

Publishing a GitHub Release (not a pre-release) runs: **Pester tests, then the image is built inside your ACR, then (after an approval) the Web App is switched to it, health-checked, and rolled back automatically if unhealthy.** Manual runs: Actions > "Sovratis: Release, build and deploy" > Run workflow with a tag.

The workflow has never run. Expect to fix small things on the first run, starting with the frontend build.

## One-time setup

### 1. Azure: identity for GitHub (OIDC, no stored secret)

```powershell
$repo = 'Ombiaxodin/sovratis-cipp-sovereign'      # owner/repo as shown on GitHub
$app  = az ad app create --display-name sovratis-github-release | ConvertFrom-Json
az ad sp create --id $app.appId | Out-Null
foreach ($env in 'build','production') {
  $body = @{ name = "gh-$env"; issuer = 'https://token.actions.githubusercontent.com'
             subject = "repo:${repo}:environment:$env"; audiences = @('api://AzureADTokenExchange') } | ConvertTo-Json -Compress
  $body | Set-Content cred.json
  az ad app federated-credential create --id $app.appId --parameters cred.json | Out-Null
}
$sp  = az ad sp show --id $app.appId --query id -o tsv
az role assignment create --assignee-object-id $sp --assignee-principal-type ServicePrincipal --role AcrPush            --scope $(az acr show -n <acr> --query id -o tsv)
az role assignment create --assignee-object-id $sp --assignee-principal-type ServicePrincipal --role 'Website Contributor' --scope $(az webapp show -n <webapp> -g <rg> --query id -o tsv)
```

The credential is bound to the repository and to the GitHub *environment*, so a fork or another branch cannot use it. Permissions are scoped to the registry and to the one Web App.

### 2. GitHub: variables, secrets, environments

| Where | Name | Value |
|---|---|---|
| Variables | `ACR_NAME` | registry name (no `.azurecr.io`) |
| Variables | `WEBAPP_NAME`, `WEBAPP_RESOURCE_GROUP` | the CIPP-NG Web App |
| Variables | `HEALTH_PATH` | **`/api/setup/health`** (the web app's own health path; the workflow default `/api/PublicPing` is untested here) |
| Variables (optional) | `DOTNET_REGISTRY`, `CRAFT_BASE` | defaults: `ghcr.io/cyberdrain`, `ghcr.io/cyberdrain/craft:latest` |
| Secrets | `AZURE_CLIENT_ID` (= `$app.appId`), `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID` | identifiers, not credentials |
| Environments | `build` | no rules |
| Environments | `production` | **Required reviewers** = the approval gate before anything reaches production |

### 3. Let the Web App pull from your ACR (once)

Give the Web App identity `AcrPull` on the registry and let it use its managed identity for pulls:

```powershell
$oid = az webapp identity show -n <webapp> -g <rg> --query principalId -o tsv
az role assignment create --assignee-object-id $oid --assignee-principal-type ServicePrincipal --role AcrPull --scope $(az acr show -n <acr> --query id -o tsv)
az webapp config set -n <webapp> -g <rg> --generic-configurations '{\"acrUseManagedIdentityCreds\": true}'
```

### 4. Turn off the upstream workflows you do not want

The fork inherited about 30 workflows. At minimum disable the ones that build or push images: `release-container`, `dev-container`, `nightly-container`, `preview-container`, `preview-cleanup`, and the scheduled `update-*` jobs. In the GitHub UI: Actions > workflow > "..." > Disable. (Left unchanged in the repository on purpose, to keep the upstream diff small.)

## Releasing

1. Merge to `main`. Create a release (tag `v1.0.1`, for example; **not** a pre-release) and publish it.
2. `test` and `build` run. `deploy` waits for approval on the `production` environment.
3. After approval the app is switched and checked on `HEALTH_PATH` (up to 10 minutes). On failure it returns to the previously running image automatically.

Tags are immutable version tags; `latest` is rejected. Manual rollback: run the workflow with the older tag, or `az webapp config container set` to it.

## Version notes

* **1.0.0** is defective (login lockout). Use **1.0.1** or newer.
* The Docker build also builds the frontend; a frontend error shows up there, not in the tests.

## Not covered

* Database/table changes are not part of a release. This fork has no data migration (greenfield).
* The app settings (`SOVRATIS_*`, `AzureWebJobsStorage`) are infrastructure, not part of the pipeline: see Runbook-Phase1-Infrastructure.md. The pipeline only changes the image.
* No staging slot. If you want zero downtime and a pre-prod check, add a deployment slot and swap after the health check.
