import { Box, Alert } from "@mui/material";
import CippFormPage from "../../../../components/CippFormPages/CippFormPage";
import CippFormSkeleton from "../../../../components/CippFormPages/CippFormSkeleton";
import { Layout as DashboardLayout } from "../../../../layouts/index";
import { useForm } from "react-hook-form";
import { useSettings } from "../../../../hooks/use-settings";
import { useEffect } from "react";
import { SafeLinksForm, safeLinksDataUtils } from "../../../../components/CippFormPages/CippSafeLinksPolicyRuleForm";
import { useRouter } from "next/router";
import { ApiGetCall } from "../../../../api/ApiCall";

const Page = () => {
  const router = useRouter();
  const { PolicyName, RuleName } = router.query;
  const userSettingsDefaults = useSettings();

  // Main form for policy configuration
  const formControl = useForm({
    mode: "onBlur",
    defaultValues: {
      tenantFilter: userSettingsDefaults.currentTenant,
      PolicyName: PolicyName,
    },
  });

  // Get existing policy and rule data
  const queryKey = `SafeLinksPolicy-${userSettingsDefaults.currentTenant}-${PolicyName}-${RuleName}`;
  const policyData = ApiGetCall({
    url: `/api/ListSafeLinksPolicyDetails?PolicyName=${encodeURIComponent(PolicyName)}&RuleName=${encodeURIComponent(RuleName)}&tenantFilter=${userSettingsDefaults.currentTenant}`,
    queryKey: queryKey,
    waiting: !!PolicyName,
    // The row actions change the rule too, so never start from cached values
    staleTime: 0,
    refetchOnReconnect: false,
  });
  // The form saves every field it shows, so it is only usable once both halves have loaded
  const { Policy: policy, Rule: rule } = policyData.data?.Results ?? {};
  const isLoaded = policyData.isSuccess && !policyData.isFetching && !!policy && !!rule;

  // Populate forms with existing data when available
  useEffect(() => {
    if (isLoaded) {
      // Combine policy and rule data
      const combinedData = {
        ...policy,
        ...rule,
        PolicyName: PolicyName,
        RuleName: RuleName,
      };

      // Use utility to populate form
      safeLinksDataUtils.populateFormData(formControl, combinedData, userSettingsDefaults, 'edit');
    }
  }, [isLoaded, policy, rule, PolicyName, RuleName, formControl, userSettingsDefaults]);

  // Use the utility to create the data formatter
  const customDataFormatter = safeLinksDataUtils.createDataFormatter(formControl, 'edit');

  return (
    <>
      <CippFormPage
        title={PolicyName ? `Safe Links Policy: ${PolicyName}` : "Safe Links Policy"}
        formPageType="Edit"
        formControl={formControl}
        customDataformatter={customDataFormatter}
        postUrl="/api/EditSafeLinkspolicy"
        queryKey={queryKey}
        isLoading={policyData.isFetching}
        allowResubmit={true}
        hideSubmit={!isLoaded}
      >
        {!PolicyName && (
          <Alert severity="info" sx={{ m: 2 }}>
            No policy selected. Open this page from the Safe Links Overview list to edit a policy.
          </Alert>
        )}
        {policyData.isFetching && <CippFormSkeleton layout={[2, 3, 3, 3, 2, 1]} />}
        {PolicyName && !isLoaded && !policyData.isFetching && (
          <Alert severity="error" sx={{ m: 2 }}>
            Could not load this policy and its rule from the selected tenant.
          </Alert>
        )}
        {isLoaded && (
          <Box sx={{ my: 2 }}>
            <Box sx={{ mb: 4 }}>
              <SafeLinksForm
                formControl={formControl}
                formType="edit"
              />
            </Box>
          </Box>
        )}
      </CippFormPage>
    </>
  );
};

Page.getLayout = (page) => <DashboardLayout allTenantsSupport={false}>{page}</DashboardLayout>;

export default Page;