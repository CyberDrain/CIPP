import { Layout as DashboardLayout } from "../../../../layouts/index";
import { CippIcons } from "../../../../utils/icon-registry"
import { CippTablePage } from "../../../../components/CippComponents/CippTablePage.jsx";
import { classificationFields } from "../../../../components/CippComponents/CippClassificationFields";

const Page = () => {
  const pageTitle = "Alerts List";

  // Define actions for alerts
  const actions = [
    {
      label: "Set status to in progress",
      type: "POST",
      icon: <CippIcons.Assignment />,
      url: "/api/ExecSetSecurityAlert",
      data: {
        GUID: "Id",
        Status: "!inProgress",
      },
      confirmText: "Are you sure you want to set the status to in progress?",
    },
    {
      label: "Set status to resolved",
      type: "POST",
      icon: <CippIcons.Done />,
      url: "/api/ExecSetSecurityAlert",
      data: {
        GUID: "Id",
        Status: "!resolved",
      },
      fields: classificationFields({ optional: true }),
      confirmText: "Are you sure you want to set the status to resolved?",
    },
    {
      label: "Set classification",
      type: "POST",
      icon: <CippIcons.FactCheck />,
      url: "/api/ExecSetSecurityAlert",
      data: {
        GUID: "Id",
      },
      fields: classificationFields(),
      confirmText: "Select what this alert turned out to be.",
    },
  ];

  // Define off-canvas details
  const offCanvas = {
    extendedInfoFields: [
      "EventDateTime", // Created on
      "Title", // Title
      "Category", // Category
      "Status", // Status
      "Severity", // Severity
      "Classification", // Classification
      "Determination", // Determination
      "Tenant", // Tenant
      "InvolvedUsers", // Involved Users
    ],
    actions: actions,
  };

  // Simplified columns for the table
  const simpleColumns = [
    "EventDateTime", // Created Date (Local)
    "Status", // Status
    "Title", // Title
    "Severity", // Severity
    "Category", // Category
    "Tenant", // Tenant
  ];

  return (
    <CippTablePage
      title={pageTitle}
      apiUrl="/api/ExecAlertsList"
      apiDataKey="Results.MSResults"
      actions={actions}
      offCanvas={offCanvas}
      simpleColumns={simpleColumns}
    />
  );
};

Page.getLayout = (page) => <DashboardLayout tenantGroupSupport={true}>{page}</DashboardLayout>;

export default Page;
