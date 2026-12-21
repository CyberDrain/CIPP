import { Layout as DashboardLayout } from "../../../../layouts/index";
import { CippTablePage } from "../../../../components/CippComponents/CippTablePage.jsx";

const Page = () => {
  const pageTitle = "Software Vulnerabilities Status";

  const knownExploit = { id: "exploitabilityLevel", value: "ExploitIs", filterFn: "contains" };
  const critical = { id: "vulnerabilitySeverityLevel", value: "Critical", filterFn: "contains" };
  const filters = [
    { filterName: "Known exploit", value: [knownExploit], type: "column" },
    { filterName: "Critical", value: [critical], type: "column" },
    { filterName: "Critical with known exploit", value: [critical, knownExploit], type: "column" },
  ];

  return (
    <CippTablePage
      title={pageTitle}
      apiUrl="/api/ListDefenderTVM"
      filters={filters}
      simpleColumns={[
        "affectedDevicesCount",
        "affectedDevices",
        "osPlatform",
        "softwareVendor",
        "softwareName",
        "vulnerabilitySeverityLevel",
        "cvssScore",
        "securityUpdateAvailable",
        "exploitabilityLevel",
        "cveId",
      ]}
    />
  );
};

Page.getLayout = (page) => <DashboardLayout allTenantsSupport={false}>{page}</DashboardLayout>;

export default Page;
