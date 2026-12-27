import {
  Alert,
  AlertTitle,
  Box,
  Button,
  Checkbox,
  Chip,
  CircularProgress,
  Collapse,
  Dialog,
  DialogActions,
  DialogContent,
  DialogTitle,
  Divider,
  FormControlLabel,
  FormGroup,
  IconButton,
  Stack,
  Step,
  StepLabel,
  Stepper,
  Tooltip,
  Typography,
  useMediaQuery,
} from "@mui/material";
import { CippIcons } from "../../utils/icon-registry"
import { ApiGetCall, ApiPostCall } from "../../api/ApiCall";
import { CippApiResults } from "./CippApiResults";
import { chunkRows } from "../../utils/backupValidation";
import { useState, useEffect, useMemo } from "react";

const TABLE_LABELS = {
  AlertSnooze: "Alert Snoozes",
  AppPermissions: "App Permissions",
  AuditLogUserExclusions: "Audit Log User Exclusions",
  BaselineAlignment: "Baseline Alignment & Deviations",
  BaselineRollouts: "Baselines",
  Baselines: "Baseline Standards",
  BaselineRolloutState: "Baseline Tenant Stages",
  BecReports: "BEC Reports",
  BecResults: "BEC Report Results",
  CippMapping: "Extension Tenant Mappings",
  CippReportTemplates: "Compliance Report Templates",
  CommunityRepos: "Community Repositories",
  Config: "CIPP Configuration",
  CustomData: "Custom Data",
  CustomDataMappings: "Custom Data Mappings",
  CustomPowershellScripts: "Custom PowerShell/Test Scripts",
  CustomRoles: "Custom Roles",
  CveExceptions: "CVE Exceptions",
  CyberInsuranceAttestations: "Cyber Insurance Attestations",
  DiagnosticsPresets: "Diagnostics Presets",
  Domains: "Domains",
  ExcludedLicenses: "Excluded Licenses",
  Extensionsconfig: "Extensions Configuration",
  FeatureFlags: "Feature Flags",
  GDAPInvites: "GDAP Invites",
  GDAPRoleTemplates: "GDAP Role Templates",
  GDAPRoles: "GDAP Roles",
  GraphPresets: "Graph Explorer Presets",
  IntegratedAppPackages: "Integrated App Packages",
  LicensePricing: "License Pricing",
  NhiReports: "NHI Reports",
  NhiResults: "NHI Report Results",
  OffboardingSnapshots: "Offboarding Snapshots",
  SAMRoles: "SAM Admin Roles",
  ScheduledTasks: "Scheduled Tasks",
  SchedulerConfig: "Scheduler Configuration",
  Settings: "Instance Settings",
  ShadowAIConfig: "Shadow AI Configuration",
  TenantGroupMembers: "Tenant Group Members",
  TenantGroups: "Tenant Groups",
  UserSettings: "User & Org Settings",
  WebhookRules: "Webhook Rules",
  tenantDrift: "Standards Drift Deviations",
  tenantMode: "Partner Tenant Mode",
  trustedIps: "IP Allow/Block Lists",
  "templates:AgentBlueprintTemplate": "Agent Blueprint Templates",
  "templates:AppApprovalTemplate": "App Approval Templates",
  "templates:AssignmentFilterTemplate": "Assignment Filter Templates",
  "templates:AudienceTemplate": "Audience Templates",
  "templates:CATemplate": "Conditional Access Templates",
  "templates:ConnectionfilterTemplate": "Connection Filter Templates",
  "templates:ContactTemplate": "Contact Templates",
  "templates:ExConnectorTemplate": "Exchange Connector Templates",
  "templates:GroupTemplate": "Group Templates",
  "templates:IntuneReusableSettingTemplate": "Intune Reusable Setting Templates",
  "templates:IntuneTemplate": "Intune Templates",
  "templates:JITAdminTemplate": "JIT Admin Templates",
  "templates:ReportingTemplate": "Reporting Templates",
  "templates:RemoteDomainTemplate": "Remote Domain Templates",
  "templates:RoleTemplate": "Role Templates",
  "templates:SafeLinksTemplate": "Safe Links Templates",
  "templates:SpamfilterTemplate": "Spam Filter Templates",
  "templates:StandardsTemplateV2": "Standards Templates",
  "templates:Templates": "App Permission Templates",
  "templates:TransportTemplate": "Transport Rule Templates",
  "templates:UserDefaultTemplate": "User Default Templates",
  "templates:settings": "Template Settings",
};

const getItemCategoryKey = (item) => {
  if (item.table === "templates") {
    return `templates:${item.PartitionKey ?? "unknown"}`;
  }
  return item.table;
};

const IGNORED_CATEGORY_KEYS = new Set();

// Must match the row key Invoke-ExecRestoreBackup builds for SelectedItems
const getItemKey = (item) => `${item.table}|${item.PartitionKey}|${item.RowKey}`;

// Returns the best human-readable display name for a backup item
export const getItemDisplayName = (item, names) => {
  const memberTenant = item.table === "TenantGroupMembers" && names?.tenants.get(item.customerId);
  if (memberTenant) return memberTenant;
  // Webhook rules have no name: use the alert comment, else the audit log type and what it matches
  if (item.table === "WebhookRules") {
    if (item.AlertComment?.trim()) return item.AlertComment.trim();
    try {
      const matches = [JSON.parse(item.Conditions)]
        .flat()
        .flatMap((c) => [c.Input].flat())
        .map((i) => i?.label ?? i?.value)
        .filter(Boolean);
      return `${item.type?.replace(/^Audit\./, "") ?? "Alert"} rule: ${matches.join(", ")}`;
    } catch {
      // fall through
    }
  }
  // For templates, the name is inside the JSON payload
  if (item.table === "templates" && item.JSON) {
    try {
      const inner = JSON.parse(item.JSON);
      const name =
        inner.displayName ||
        inner.DisplayName ||
        inner.Displayname ||
        inner.templateName ||
        inner.name ||
        inner.Name;
      if (name && typeof name === "string" && name.trim()) return name.trim();
    } catch {
      // fall through
    }
  }
  // Try common named properties across all tables
  const candidates = [
    item.displayName,
    item.name,
    item.Name,
    item.Product_Display_Name,
    item.GroupName,
    item.RoleName,
    item.DisplayName,
    item.ScriptName,
    item.templateName,
    item.TemplateName,
    item.AppName,
    item.IntegrationName,
    item.standardName,
    item.TenantName,
    item.Reference,
    item.customerId,
  ];
  for (const c of candidates) {
    if (c && typeof c === "string" && c.trim()) return c.trim();
  }
  // Fall back to cleaned RowKey
  const rowKey = item.RowKey ?? "";
  if (item.table === "templates" && item.PartitionKey) {
    const stripped = rowKey
      .replace(new RegExp(`\\.${item.PartitionKey}\\.json$`), "")
      .replace(/\.json$/, "");
    return stripped || rowKey;
  }
  return rowKey.replace(/\.json$/, "") || rowKey;
};

// The line under an item's name: a webhook rule's tenants, a member's group, else the row key
export const getItemSubtitle = (item, name, names) => {
  if (item.table === "TenantGroupMembers") {
    return `Group: ${names?.groups.get(item.GroupId) ?? item.GroupId}`;
  }
  if (item.table === "WebhookRules") {
    try {
      const labels = [JSON.parse(item.Tenants)]
        .flat()
        .map((t) => t?.label ?? t?.value)
        .filter(Boolean);
      return labels.length ? labels.join(", ") : null;
    } catch {
      return null;
    }
  }
  return name !== item.RowKey && item.RowKey ? item.RowKey.replace(/\.json$/, "") : null;
};

const WIZARD_STEPS =["Validation", "Select Categories", "Confirm & Restore"];

export const CippRestoreWizard = ({
  open,
  onClose,
  validationResult,
  backupFile,
  backupData,
  backupName,
  isLoading = false,
}) => {
  const mdDown = useMediaQuery((theme) => theme.breakpoints.down("md"));
  const [step, setStep] = useState(0);
  const [selection, setSelection] = useState({ source: null, keys: null });
  const [expandedCategories, setExpandedCategories] = useState({});

  const handleToggleExpand = (key) =>
    setExpandedCategories((prev) => ({ ...prev, [key]: !prev[key] }));

  const restoreAction = ApiPostCall({
    urlFromData: true,
    relatedQueryKeys: ["BackupList"],
  });

  const categories = useMemo(() => {
    if (!Array.isArray(backupData)) return [];
    const itemsByKey = {};
    backupData.forEach((item) => {
      const key = getItemCategoryKey(item);
      (itemsByKey[key] ||= []).push(item);
    });
    return Object.entries(itemsByKey)
      .filter(([key]) => !IGNORED_CATEGORY_KEYS.has(key))
      .sort((a, b) => (TABLE_LABELS[a[0]] || a[0]).localeCompare(TABLE_LABELS[b[0]] || b[0]))
      .map(([key, items]) => ({
        key,
        label: TABLE_LABELS[key] || key,
        count: items.length,
        items,
        itemKeys: items.map(getItemKey),
      }));
  }, [backupData]);

  // Same query as the tenant selector, so it is usually cached. GDAP tenants are not in the backup.
  const tenantList = ApiGetCall({
    url: "/api/listTenants",
    data: { AllTenantSelector: true },
    queryKey: "TenantSelector",
    refetchOnMount: false,
    refetchOnReconnect: false,
    keepPreviousData: true,
  });
  const names = useMemo(
    () => ({
      tenants: new Map(
        (Array.isArray(tenantList.data) ? tenantList.data : []).map((t) => [
          t.customerId,
          t.displayName,
        ]),
      ),
      groups: new Map(
        (Array.isArray(backupData) ? backupData : [])
          .filter((r) => r.table === "TenantGroups")
          .map((r) => [r.RowKey, r.Name]),
      ),
    }),
    [tenantList.data, backupData],
  );

  useEffect(() => {
    if (open) {
      setStep(0);
      setExpandedCategories({});
      restoreAction.reset();
    }
  }, [open]);

  const allKeys = useMemo(() => categories.flatMap((c) => c.itemKeys), [categories]);
  const allKeySet = useMemo(() => new Set(allKeys), [allKeys]);
  // A selection made for an earlier backup does not apply: start from everything selected.
  const selectedKeys = selection.source === allKeys ? selection.keys : allKeySet;
  const setSelectedKeys = (update) =>
    setSelection({
      source: allKeys,
      keys: typeof update === "function" ? update(selectedKeys) : update,
    });

  // Selected item count per category key
  const selectedByCategory = useMemo(
    () =>
      Object.fromEntries(
        categories.map((c) => [c.key, c.itemKeys.filter((k) => selectedKeys.has(k)).length]),
      ),
    [categories, selectedKeys],
  );

  const selectedCount = categories.filter((c) => selectedByCategory[c.key] > 0).length;
  const totalCount = categories.length;

  const filteredData = useMemo(
    () =>
      Array.isArray(backupData)
        ? backupData.filter((item) => selectedKeys.has(getItemKey(item)))
        : [],
    [backupData, selectedKeys],
  );

  const handleSelectAll = () => setSelectedKeys(new Set(allKeys));

  const handleDeselectAll = () => setSelectedKeys(new Set());

  const handleToggleCategory = (cat) =>
    setSelectedKeys((prev) => {
      const next = new Set(prev);
      const allSelected = selectedByCategory[cat.key] === cat.count;
      cat.itemKeys.forEach((k) => (allSelected ? next.delete(k) : next.add(k)));
      return next;
    });

  const handleToggleItem = (key) =>
    setSelectedKeys((prev) => {
      const next = new Set(prev);
      if (next.has(key)) next.delete(key);
      else next.add(key);
      return next;
    });

  const handleConfirmRestore = () => {
    if (backupName) {
      // Blob backup: let the API fetch and filter server-side. Whole categories go by name,
      // partly selected ones by row.
      const selectedTypes = categories
        .filter((c) => selectedByCategory[c.key] === c.count)
        .map((c) => c.key);
      const selectedItems = categories
        .filter((c) => selectedByCategory[c.key] > 0 && selectedByCategory[c.key] < c.count)
        .flatMap((c) => c.itemKeys.filter((k) => selectedKeys.has(k)));
      restoreAction.mutate({
        url: "/api/ExecRestoreBackup",
        data: { BackupName: backupName, SelectedTypes: selectedTypes, SelectedItems: selectedItems },
      });
    } else {
      // File upload: post the selected rows a few MB at a time
      restoreAction.mutate({
        url: "/api/ExecRestoreBackup",
        data: chunkRows(filteredData),
        bulkRequest: true,
      });
    }
  };

  // Step 0 — Validation summary
  const StepValidation = () => (
    <Stack spacing={2}>
      {backupFile && (
        <Box>
          <Typography
            variant="subtitle1"
            sx={{ display: "flex", alignItems: "center", gap: 1, mb: 1 }}
          >
            <CippIcons.UploadFile color="primary" fontSize="small" />
            <strong>Backup Source</strong>
          </Typography>
          <Box
            sx={{
              p: 2,
              bgcolor: (theme) => (theme.palette.mode === "dark" ? "grey.800" : "grey.50"),
              borderRadius: 1,
              border: (theme) => `1px solid ${theme.palette.divider}`,
            }}
          >
            <Stack spacing={0.5}>
              <Typography variant="body2">
                <strong>Name:</strong> {backupFile.name}
              </Typography>
              {backupFile.size != null && (
                <Typography variant="body2">
                  <strong>Size:</strong> {(backupFile.size / 1024 / 1024).toFixed(2)} MB
                </Typography>
              )}
              {backupFile.lastModified && (
                <Typography variant="body2">
                  <strong>Date:</strong> {backupFile.lastModified.toLocaleString()}
                </Typography>
              )}
            </Stack>
          </Box>
        </Box>
      )}

      {validationResult &&
        (validationResult.isValid ? (
          <Alert severity="success" icon={<CippIcons.CheckCircle />}>
            <AlertTitle>Validation Passed</AlertTitle>
            <Typography variant="body2">
              {validationResult.validRows} valid rows across {categories.length} categories.
              {validationResult.repaired && " Minor issues were automatically repaired."}
            </Typography>
            {validationResult.warnings?.length > 0 && (
              <Box sx={{ mt: 1 }}>
                {validationResult.warnings.map((w, i) => (
                  <Typography key={i} variant="body2" sx={{
                    color: "warning.main"
                  }}>
                    ⚠ {w}
                  </Typography>
                ))}
              </Box>
            )}
          </Alert>
        ) : (
          <Alert severity="error" icon={<CippIcons.Error />}>
            <AlertTitle>Validation Failed</AlertTitle>
            <Typography variant="body2" sx={{ mb: 1 }}>
              This backup cannot be restored safely.
            </Typography>
            {validationResult.errors?.map((err, i) => (
              <Typography key={i} variant="body2">
                • {err}
              </Typography>
            ))}
          </Alert>
        ))}
    </Stack>
  );

  // Step 1 — Category selection
  const StepSelectCategories = () => (
    <Stack spacing={2}>
      <Box sx={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
        <Typography variant="body2" sx={{
          color: "text.secondary"
        }}>
          {selectedCount} of {totalCount} categories selected ({filteredData.length} of{" "}
          {allKeys.length} items)
        </Typography>
        <Stack direction="row" spacing={1}>
          <Button
            size="small"
            startIcon={<CippIcons.DoneAll />}
            onClick={handleSelectAll}
            disabled={selectedCount === totalCount}
          >
            All
          </Button>
          <Button
            size="small"
            startIcon={<CippIcons.DeselectOutlined />}
            onClick={handleDeselectAll}
            disabled={selectedCount === 0}
          >
            None
          </Button>
        </Stack>
      </Box>
      <Divider />
      {/* FormGroup wraps by default, which sizes the column to the longest item name */}
      <FormGroup sx={{ width: "100%", flexWrap: "nowrap" }}>
        <Stack spacing={0}>
          {categories.map((cat) => {
            const items = cat.items;
            const selectedInCat = selectedByCategory[cat.key];
            const isExpanded = !!expandedCategories[cat.key];
            return (
              <Box key={cat.key} sx={{ width: "100%", minWidth: 0 }}>
                <Box sx={{ display: "flex", alignItems: "center", width: "100%", minWidth: 0 }}>
                  <FormControlLabel
                    sx={{ flex: 1, mr: 0, minWidth: 0, overflow: "hidden" }}
                    control={
                      <Checkbox
                        checked={selectedInCat === cat.count}
                        indeterminate={selectedInCat > 0 && selectedInCat < cat.count}
                        onChange={() => handleToggleCategory(cat)}
                        size="small"
                      />
                    }
                    label={
                      <Box
                        sx={{
                          display: "flex",
                          alignItems: "center",
                          gap: 1,
                          minWidth: 0,
                          overflow: "hidden",
                        }}
                      >
                        <Typography variant="body2" noWrap>
                          {cat.label}
                        </Typography>
                        <Chip
                          label={
                            selectedInCat === cat.count ? cat.count : `${selectedInCat} / ${cat.count}`
                          }
                          size="small"
                          variant="outlined"
                          sx={{ flexShrink: 0 }}
                        />
                      </Box>
                    }
                  />
                  <Tooltip title={isExpanded ? "Hide items" : "Choose items"}>
                    <IconButton size="small" onClick={() => handleToggleExpand(cat.key)}>
                      {isExpanded ? (
                        <CippIcons.ExpandLess fontSize="small" />
                      ) : (
                        <CippIcons.ExpandMore fontSize="small" />
                      )}
                    </IconButton>
                  </Tooltip>
                </Box>
                <Collapse in={isExpanded} unmountOnExit sx={{ overflow: "hidden" }}>
                  <Box
                    sx={{
                      mr: 0.5,
                      mb: 1,
                      maxHeight: 300,
                      overflowY: "auto",
                      overflowX: "hidden",
                      bgcolor: (theme) => (theme.palette.mode === "dark" ? "grey.900" : "grey.50"),
                      borderRadius: 1,
                      border: (theme) => `1px solid ${theme.palette.divider}`,
                    }}
                  >
                    {items.map((item, i) => {
                      const name = getItemDisplayName(item, names);
                      const sub = getItemSubtitle(item, name, names);
                      const itemKey = cat.itemKeys[i];
                      return (
                        <Box
                          key={itemKey}
                          sx={{ px: 0.5, display: "flex", alignItems: "center", minWidth: 0 }}
                        >
                          <Checkbox
                            size="small"
                            sx={{ p: 0.5 }}
                            checked={selectedKeys.has(itemKey)}
                            onChange={() => handleToggleItem(itemKey)}
                            slotProps={{ input: { "aria-label": name } }}
                          />
                          <Box sx={{ minWidth: 0 }}>
                          <Typography
                            variant="caption"
                            title={name}
                            sx={{
                              display: "block",
                              whiteSpace: "nowrap",
                              overflow: "hidden",
                              textOverflow: "ellipsis",
                            }}
                          >
                            {name}
                          </Typography>
                          {sub && (
                            <Typography
                              variant="caption"
                              title={sub}
                              sx={{
                                color: "text.secondary",
                                display: "block",
                                whiteSpace: "nowrap",
                                overflow: "hidden",
                                textOverflow: "ellipsis"
                              }}>
                              {sub}
                            </Typography>
                          )}
                          </Box>
                        </Box>
                      );
                    })}
                  </Box>
                </Collapse>
              </Box>
            );
          })}
        </Stack>
      </FormGroup>
    </Stack>
  );

  // Step 2 — Confirm and results
  const StepConfirm = () => (
    <Stack spacing={2}>
      {!restoreAction.isSuccess && (
        <Alert severity="warning" icon={<CippIcons.Warning />}>
          <AlertTitle>Confirm Restore</AlertTitle>
          This will overwrite your current CIPP configuration for the selected categories. This
          action cannot be undone.
        </Alert>
      )}
      <Box>
        <Typography variant="subtitle2" gutterBottom>
          {selectedCount} {selectedCount === 1 ? "category" : "categories"} ({filteredData.length}{" "}
          items) selected for restore:
        </Typography>
        <Stack
          useFlexGap
          direction="row"
          sx={{
            flexWrap: "wrap",
            gap: 1,
            mt: 1
          }}>
          {categories
            .filter((c) => selectedByCategory[c.key] > 0)
            .map((c) => (
              <Chip
                key={c.key}
                label={
                  selectedByCategory[c.key] === c.count
                    ? `${c.label} (${c.count})`
                    : `${c.label} (${selectedByCategory[c.key]} of ${c.count})`
                }
                color="primary"
                variant="outlined"
                size="small"
              />
            ))}
        </Stack>
      </Box>
      <CippApiResults apiObject={restoreAction} />
    </Stack>
  );

  const StepComponents = [StepValidation, StepSelectCategories, StepConfirm];
  // Called, not mounted as <CurrentStep />: a component defined in render remounts on every
  // state change, which would reset the item list's scroll position on each checkbox click.
  const renderStep = StepComponents[step];

  const canProceed =
    step === 0 ? validationResult?.isValid : step === 1 ? selectedCount > 0 : false;

  return (
    <Dialog open={open} onClose={onClose} fullWidth size="lg" fullScreen={mdDown}>
      <DialogTitle sx={{ display: "flex", alignItems: "center", gap: 1, p: 2 }}>
        <CippIcons.SettingsBackupRestore />
        Restore Backup
      </DialogTitle>
      {!isLoading && (
        <>
          <Divider sx={{ mb: 2 }} />
          <Box sx={{ px: 3, pb: 2 }}>
            <Stepper activeStep={step} alternativeLabel>
              {WIZARD_STEPS.map((label) => (
                <Step key={label}>
                  <StepLabel>{label}</StepLabel>
                </Step>
              ))}
            </Stepper>
          </Box>
        </>
      )}
      <DialogContent dividers={true} sx={{ overflowY: "auto", flex: 1, px: 3, pt: 2 }}>
        {isLoading ? (
          <Box
            sx={{
              display: "flex",
              flexDirection: "column",
              alignItems: "center",
              justifyContent: "center",
              py: 8,
              gap: 2,
            }}
          >
            <CircularProgress />
            <Typography variant="body2" sx={{
              color: "text.secondary"
            }}>
              Loading backup&hellip;
            </Typography>
          </Box>
        ) : (
          renderStep()
        )}
      </DialogContent>
      <DialogActions sx={{ p: 2 }}>
        <Button color="inherit" onClick={onClose}>
          {restoreAction.isSuccess ? "Close" : "Cancel"}
        </Button>
        {!isLoading && step > 0 && !restoreAction.isSuccess && (
          <Button startIcon={<CippIcons.NavigateBefore />} onClick={() => setStep((s) => s - 1)}>
            Back
          </Button>
        )}
        {!isLoading && step < WIZARD_STEPS.length - 1 && (
          <Button
            variant="contained"
            endIcon={<CippIcons.NavigateNext />}
            onClick={() => setStep((s) => s + 1)}
            disabled={!canProceed}
          >
            Next
          </Button>
        )}
        {!isLoading && step === WIZARD_STEPS.length - 1 && !restoreAction.isSuccess && (
          <Button
            variant="contained"
            color="warning"
            startIcon={<CippIcons.SettingsBackupRestore />}
            onClick={handleConfirmRestore}
            disabled={selectedCount === 0 || restoreAction.isPending}
          >
            Restore
          </Button>
        )}
      </DialogActions>
    </Dialog>
  );
};

export default CippRestoreWizard;
