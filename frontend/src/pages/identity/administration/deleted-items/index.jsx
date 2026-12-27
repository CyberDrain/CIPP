import { Layout as DashboardLayout } from "../../../../layouts/index";
import { CippIcons } from "../../../../utils/icon-registry"
import { CippTablePage } from "../../../../components/CippComponents/CippTablePage.jsx";

const Page = () => {
  const pageTitle = "Deleted Items";

  const actions = [
    {
      label: "Restore Object",
      type: "POST",
      icon: <CippIcons.RestoreFromTrash />,
      url: "/api/ExecRestoreDeleted",
      data: { ID: "id", userPrincipalName: "userPrincipalName", displayName: "displayName" },
      confirmText: "Are you sure you want to restore this object?",
      multiPost: false,
    },
    {
      label: "Permanently Delete Object",
      type: "POST",
      icon: <CippIcons.Warning />,
      url: "/api/RemoveDeletedObject",
      data: { ID: "id", userPrincipalName: "userPrincipalName", displayName: "displayName" },
      confirmText:
        "Are you sure you want to permanently delete this object? This action cannot be undone.",
      multiPost: false,
    },
  ];

  const offCanvas = {
    extendedInfoFields: [
      "createdDateTime", // Created on
      "userPrincipalName", // UPN
      "givenName", // Given Name
      "surname", // Surname
      "jobTitle", // Job Title
      "LicJoined", // Licenses
      "businessPhones", // Business Phone
      "mobilePhone", // Mobile Phone
      "mail", // Mail
      "city", // City
      "department", // Department
      "onPremisesLastSyncDateTime", // OnPrem Last Sync
      "deviceId", // Device ID
      "operatingSystem", // OS
      "trustType", // Join Type
      "approximateLastSignInDateTime", // Last Sign-In
      "id", // Unique ID
    ],
    actions: actions,
  };

  const columns = [
    "displayName", // Display Name
    "TargetType", // Type
    "userPrincipalName", // User Principal Name
    "deletedDateTime", // Deleted on
    "onPremisesSyncEnabled", // AD Synced
  ];

  const typeFilter = (filterName, type) => ({
    filterName,
    value: [{ id: "TargetType", value: type, filterFn: "equals" }],
    type: "column",
  });

  const filters = [
    typeFilter("Users", "User"),
    typeFilter("Groups", "Group"),
    typeFilter("Devices", "Device"),
    typeFilter("Applications", "Application"),
    typeFilter("Service Principals", "Service Principal"),
  ];

  return (
    <CippTablePage
      title={pageTitle}
      apiUrl="/api/ListDeletedItems"
      actions={actions}
      offCanvas={offCanvas}
      simpleColumns={columns}
      filters={filters}
    />
  );
};

Page.getLayout = (page) => <DashboardLayout>{page}</DashboardLayout>;

export default Page;
