
import { CippIcons } from "../../../../utils/icon-registry"
import { Layout as DashboardLayout } from "../../../../layouts/index";
import { CippTablePage } from "../../../../components/CippComponents/CippTablePage.jsx";
import { useSettings } from "../../../../hooks/use-settings";
import { isMultiTenant } from "../../../../utils/tenant-selection";

const Page = () => {
  const pageTitle = "Analytics Device Score Report";
  const tenantFilter = useSettings().currentTenant;

  // Actions from the source file
  const actions = [
    {
      label: "View Device",
      link: isMultiTenant(tenantFilter)
        ? "/endpoint/MEM/devices/device?deviceId=[id]&tenantFilter=[Tenant]"
        : `/endpoint/MEM/devices/device?deviceId=[id]&tenantFilter=${tenantFilter}`,
      pinned: true,
      color: "info",
      icon: <CippIcons.Laptop />,
      multiPost: false,
      hideCondition: (row) => !row.id,
    },
    {
      label: "View in Intune",
      link: `https://intune.microsoft.com/${isMultiTenant(tenantFilter) ? "[Tenant]" : tenantFilter}/#view/Microsoft_Intune_Devices/DeviceSettingsMenuBlade/~/overview/mdmDeviceId/[id]`,
      pinned: true,
      color: "info",
      icon: <CippIcons.EyeIcon />,
      target: "_blank",
      multiPost: false,
      external: true,
    },
  ];

  // OffCanvas details based on the source file
  const offCanvas = {
    extendedInfoFields: [
        "id",
        "deviceName",
        "model",
        "manufacturer",
        "endpointAnalyticsScore",
        "startupPerformanceScore",
        "appReliabilityScore",
        "workFromAnywhereScore",
        "meanResourceSpikeTimeScore",
        "batteryHealthScore",
        "healthStatus",
    ],
    actions: actions,
  };

  return (
    <CippTablePage
      title={pageTitle}
      apiUrl="/api/ListGraphRequest"
      apiData={{
        Endpoint: "deviceManagement/userExperienceAnalyticsDeviceScores",
        manualPagination: true,
        $top: 999,
      }}
      apiDataKey="Results"
      actions={actions}
      offCanvas={offCanvas}
      simpleColumns={[
        "deviceName",
        "model",
        "manufacturer",
        "endpointAnalyticsScore",
        "startupPerformanceScore",
        "appReliabilityScore",
        "workFromAnywhereScore",
        "meanResourceSpikeTimeScore",
        "batteryHealthScore",
        "healthStatus",
      ]}
    />
  );
};

Page.getLayout = (page) => <DashboardLayout tenantGroupSupport={true}>{page}</DashboardLayout>;

export default Page;
