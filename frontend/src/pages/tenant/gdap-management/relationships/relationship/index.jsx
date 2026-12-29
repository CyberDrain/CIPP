import { CippHead } from "../../../../../components/CippComponents/CippHead";
import { Layout as DashboardLayout } from "../../../../../layouts/index";
import { CippIcons } from "../../../../../utils/icon-registry"
import { useRouter } from "next/router";
import { ApiGetCall } from "../../../../../api/ApiCall";
import CippFormSkeleton from "../../../../../components/CippFormPages/CippFormSkeleton";
import { HeaderedTabbedLayout } from "../../../../../layouts/HeaderedTabbedLayout";
import { CippGdapRelationshipSwitcher } from "../../../../../components/CippComponents/CippGdapRelationshipSwitcher";
import tabOptions from "./tabOptions.json";
import { Box, Grid, Stack } from "@mui/system";
import { CippTimeAgo } from "../../../../../components/CippComponents/CippTimeAgo";
import { getCippTranslation } from "../../../../../utils/get-cipp-translation";
import { CippPropertyListCard } from "../../../../../components/CippCards/CippPropertyListCard";
import { getCippFormatting } from "../../../../../utils/get-cipp-formatting";
import { CippDataTable } from "../../../../../components/CippTable/CippDataTable";
import { Alert, Link } from "@mui/material";
import CIPPDefaultGDAPRoles from "../../../../../data/CIPPDefaultGDAPRoles.json";
import { CippCopyToClipBoard } from "../../../../../components/CippComponents/CippCopyToClipboard";
import CippGdapActions from "../../../../../components/CippComponents/CippGdapActions";

const Page = () => {
  const router = useRouter();
  const { id } = router.query;

  const relationshipRequest = ApiGetCall({
    url: `/api/ListGDAPRelationships?id=${id}`,
    queryKey: `ListRelationships-${id}`,
  });
  const relationshipData = relationshipRequest.data?.Results?.[0];

  const getRelationshipType = (relationshipName) => {
    if (relationshipName.startsWith("MLT_")) {
      return "Microsoft-Led Transition (MLT)";
    } else if (
      relationshipName.startsWith("CIPP_") ||
      relationshipName.match(/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/)
    ) {
      return "CIPP";
    } else if (relationshipName.startsWith("LHSetup_")) {
      return "Lighthouse";
    } else {
      return "Manual";
    }
  };

  // Set the title and subtitle for the layout
  const title = relationshipRequest.isSuccess
    ? (relationshipRequest.data?.Results?.[0]?.customer?.displayName ?? "No Customer Set") +
      " - " +
      relationshipRequest.data?.Results?.[0]?.displayName
    : "Loading...";

  const subtitle = relationshipRequest.isSuccess
    ? [
        {
          icon: <CippIcons.Schedule />,
          text: (
            <>
              Created{" "}
              <CippTimeAgo
                data={new Date(relationshipRequest.data?.Results?.[0]?.createdDateTime)}
              />{" "}
            </>
          ),
        },
      ]
    : [];

  let relationshipProperties = [];
  if (relationshipRequest.isSuccess) {
    relationshipProperties = [
      {
        label: "Customer",
        value: relationshipData?.customer?.displayName ?? "N/A",
      },
      {
        label: "Tenant ID",
        value: relationshipData?.customer?.tenantId ?? "N/A",
      },
      {
        label: "Relationship Type",
        value: getRelationshipType(relationshipData?.displayName),
      },
      {
        label: "Relationship ID",
        value: (
          <>
            {relationshipData?.id}
            <CippCopyToClipBoard text={relationshipData?.id} />
          </>
        ),
      },
      {
        label: "Status",
        value: getCippTranslation(relationshipData?.status, "status"),
      },
      {
        label: "Auto Extend Duration",
        value:
          relationshipData?.autoExtendDuration == "PT0S"
            ? "Not eligible for auto-extend"
            : getCippFormatting(relationshipData?.autoExtendDuration, "autoExtendDuration", "text"),
      },
      {
        label: "Activated Date",
        value: getCippFormatting(relationshipData?.activatedDateTime, "activatedDateTime", "date"),
      },
      {
        label: "Last Modified Date",
        value: getCippFormatting(relationshipData?.lastModifiedDateTime, "lastModifiedDateTime", "date"),
      },
      {
        label: "End Date",
        value: getCippFormatting(relationshipData?.endDateTime, "endDateTime", "date"),
      },
    ];
    if (relationshipData?.status === "approvalPending") {
      relationshipProperties.push({
        label: "Invite URL",
        value: getCippFormatting(
          "https://admin.cloud.microsoft/?#/partners/invitation/granularAdminRelationships/" +
            relationshipData?.id,
          "InviteUrl",
          "url"
        ),
      });
    }
  }

  return (
    <HeaderedTabbedLayout
      // An open action dialog belongs to the relationship it was opened on
      key={id}
      tabOptions={tabOptions}
      title={title}
      titleControl={<CippGdapRelationshipSwitcher title={title} currentRelationshipId={id} />}
      subtitle={subtitle}
      isFetching={relationshipRequest.isLoading}
      actions={CippGdapActions()}
      actionsData={relationshipData}
    >
      <CippHead title={title} />
      {relationshipRequest.isLoading && <CippFormSkeleton layout={[2, 1, 2, 2]} />}
      {relationshipRequest.isSuccess && (
        <Box
          sx={{
            flexGrow: 1,
            pt: 2,
          }}
        >
          <Stack spacing={3}>
            {relationshipRequest?.data?.Results?.[0]?.displayName.startsWith("MLT_") && (
              <Alert severity="warning">
                This relationship is a Microsoft-Led Transition (MLT) relationship and only has Read
                permissions.
              </Alert>
            )}
            {/* create alert for relationship with global administrator */}
            {relationshipRequest?.data?.Results?.[0]?.accessDetails?.unifiedRoles?.find((role) => {
              return role.roleDefinitionId === "62e90394-69f5-4237-9190-012177145e10";
            }) && (
              <Alert severity="warning">
                This relationship has Global Administrator access and is not eligible for automatic
                extension.
              </Alert>
            )}
            {CIPPDefaultGDAPRoles.every((role) =>
              relationshipRequest?.data?.Results?.[0]?.accessDetails?.unifiedRoles?.some(
                (relationshipRole) => relationshipRole.roleDefinitionId === role.value
              )
            ) ? (
              <Alert severity="success">
                This relationship has all the CIPP recommended roles.
              </Alert>
            ) : (
              <Alert severity="warning">
                This relationship does not have all the CIPP recommended roles. See the{" "}
                <Link
                  href="https://docs.cipp.app/setup/maintaining-cipp/recommended-roles"
                  target="_blank"
                  rel="noreferrer"
                >
                  Recommended Roles
                </Link>{" "}
                documentation for more information.
              </Alert>
            )}
            <Grid container spacing={2}>
              <Grid size={{ xs: 12, md: 8 }}>
                <CippPropertyListCard
                  layout="double"
                  title="Relationship Details"
                  showDivider={false}
                  propertyItems={relationshipProperties}
                />
              </Grid>
              <Grid size={{ xs: 12, md: 4 }}>
                <CippDataTable
                  title="Approved Roles"
                  simple={true}
                  data={relationshipRequest?.data?.Results?.[0]?.accessDetails.unifiedRoles}
                  simpleColumns={["roleDefinitionId"]}
                />
              </Grid>
            </Grid>
          </Stack>
        </Box>
      )}
    </HeaderedTabbedLayout>
  );
};

Page.getLayout = (page) => <DashboardLayout usesTenant={false}>{page}</DashboardLayout>;

export default Page;
