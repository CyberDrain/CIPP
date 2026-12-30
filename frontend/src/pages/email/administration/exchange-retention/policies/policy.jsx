import { useForm } from "react-hook-form";
import { useEffect, useMemo } from "react";
import { useRouter } from "next/router";
import { Layout as DashboardLayout } from "../../../../../layouts/index";
import CippFormPage from "../../../../../components/CippFormPages/CippFormPage";
import CippFormSkeleton from "../../../../../components/CippFormPages/CippFormSkeleton";
import { useSettings } from "../../../../../hooks/use-settings";
import { Grid } from "@mui/system";
import { Alert, Divider } from "@mui/material";
import CippFormComponent from "../../../../../components/CippComponents/CippFormComponent";
import { ApiGetCall } from "../../../../../api/ApiCall";
import { getCippError } from "../../../../../utils/get-cipp-error";

const RetentionPolicy = () => {
  const userSettingsDefaults = useSettings();
  const router = useRouter();
  const { name } = router.query;
  const isEdit = !!name;

  const formControl = useForm({
    mode: "onChange",
    defaultValues: {
      tenantFilter: userSettingsDefaults.currentTenant,
      Name: "",
      RetentionPolicyTagLinks: [],
    },
  });

  // Get existing policy data if editing
  const existingPolicyRequest = ApiGetCall({
    url: `/api/ExecManageRetentionPolicies?tenantFilter=${userSettingsDefaults.currentTenant}${isEdit ? `&name=${encodeURIComponent(name)}` : ''}`,
    queryKey: `RetentionPolicy-${name}-${userSettingsDefaults.currentTenant}`,
    waiting: isEdit,
    staleTime: 0,
    refetchOnReconnect: false,
  });

  // Get available retention tags
  const retentionTagsRequest = ApiGetCall({
    url: `/api/ExecManageRetentionTags?tenantFilter=${userSettingsDefaults.currentTenant}`,
    queryKey: `RetentionTags-ForManagement${userSettingsDefaults.currentTenant}`,
    staleTime: 0,
    refetchOnReconnect: false,
  });

  const availableTags = useMemo(() => {
    if (!retentionTagsRequest.isSuccess || !retentionTagsRequest.data) {
      return [];
    }
      
    return retentionTagsRequest.data.map(tag => ({
      label: `${tag.Name} (${tag.Type})`,
      value: tag.Name,
    }));
  }, [retentionTagsRequest.isSuccess, retentionTagsRequest.data]);

  // Pre-fill form when editing
  useEffect(() => {
    if (isEdit && existingPolicyRequest.isSuccess && existingPolicyRequest.data && retentionTagsRequest.isSuccess) {
      const policy = existingPolicyRequest.data;
      
      // The tag list leaves out system tags. Keep those by name, a save removes every tag that is not sent
      const selectedTags = policy.RetentionPolicyTagLinks.map(tagName => 
        availableTags.find(tag => tag.value === tagName) ?? { label: tagName, value: tagName }
      );

      formControl.reset({
        tenantFilter: userSettingsDefaults.currentTenant,
        Name: policy.Name,
        RetentionPolicyTagLinks: selectedTags,
      });
    }
  }, [
    isEdit, 
    existingPolicyRequest.isSuccess, 
    existingPolicyRequest.data, 
    retentionTagsRequest.isSuccess,
    availableTags,
    userSettingsDefaults.currentTenant,
    formControl
  ]);

  // An unloaded form holds no tags, and saving that would remove every tag from the policy
  const requests = isEdit ? [existingPolicyRequest, retentionTagsRequest] : [retentionTagsRequest];
  // A cancelled or paused read leaves an older cached copy behind, which counts as a success
  const isLoaded = requests.every(
    (request) => request.isSuccess && request.isFetchedAfterMount && !request.isFetching
  );
  const loadError = requests.find((request) => request.isError && !request.isFetching)?.error;

  return (
    <CippFormPage
      formControl={formControl}
      queryKey={`RetentionPolicies-${userSettingsDefaults.currentTenant}`}
      title={isEdit ? `Retention Policy: ${name}` : "Retention Policy"}
      formPageType={isEdit ? "Edit" : "Add"}
      postUrl="/api/ExecManageRetentionPolicies"
      resetForm={false}
      hideSubmit={!isLoaded}
      customDataformatter={(values) => {
        // Extract tag names from the selected tag objects
        const tagNames = values.RetentionPolicyTagLinks?.map(tag => 
          typeof tag === 'string' ? tag : tag.value
        ) || [];

        if (isEdit) {
          return {
            ModifyPolicies: [{
              Identity: name,
              Name: values.Name,
              RetentionPolicyTagLinks: tagNames,
            }],
            tenantFilter: values.tenantFilter,
          };
        } else {
          return {
            CreatePolicies: [{
              Name: values.Name,
              RetentionPolicyTagLinks: tagNames,
            }],
            tenantFilter: values.tenantFilter,
          };
        }
      }}
    >
      {!isLoaded && !loadError && <CippFormSkeleton layout={[2, 2, 1]} />}
      {loadError && <Alert severity="error">{getCippError(loadError)}</Alert>}
      {isLoaded && (
        <Grid container spacing={2}>
          {/* Policy Name */}
          <Grid size={{ md: 12, xs: 12 }}>
            <CippFormComponent
              type="textField"
              label="Policy Name"
              name="Name"
              formControl={formControl}
              validators={{ required: "Policy name is required" }}
            />
          </Grid>

          <Divider sx={{ my: 2, width: "100%" }} />

          {/* Retention Tags */}
          <Grid size={{ md: 12, xs: 12 }}>
            <CippFormComponent
              type="autoComplete"
              label="Retention Tags"
              name="RetentionPolicyTagLinks"
              multiple={true}
              creatable={false}
              options={availableTags}
              formControl={formControl}
              helperText="Select the retention tags to include in this policy"
            />
          </Grid>
        </Grid>
      )}
    </CippFormPage>
  );
};

RetentionPolicy.getLayout = (page) => <DashboardLayout usesTenant={false}>{page}</DashboardLayout>;

export default RetentionPolicy;