import { Layout as DashboardLayout } from "../../../layouts/index";
import { CippIcons } from "../../../utils/icon-registry"
import { CippTablePage } from "../../../components/CippComponents/CippTablePage.jsx";
import { Button, Tooltip } from "@mui/material";
import { BreachSearchDialog } from "../../../components/CippComponents/BreachSearchDialog";
import { useDialog } from "../../../hooks/use-dialog";
import { useSettings } from "../../../hooks/use-settings";
import { isMultiTenant } from "../../../utils/tenant-selection";

const Page = () => {
  const pageTitle = "Potential Breached passwords and information";
  const apiUrl = "/api/ListBreachesTenant";
  const breachSearchDialog = useDialog();
  const currentTenant = useSettings().currentTenant;
  const multiTenant = isMultiTenant(currentTenant);
  
  const actions = [
    {
      label: "View User",
      link: "/tools/breachlookup?account=[email]",
      multiPost: false,
      icon: <CippIcons.EyeIcon />,
      color: "success",
    },
  ];

  return (
    <>
      <CippTablePage
        actions={actions}
        title={pageTitle}
        apiUrl={apiUrl}
        simpleColumns={["email", "password", "sources"]}
        tenantInTitle={false}
        cardButton={
          <>
            <Tooltip
              title={multiTenant ? "Select a single tenant to run a breach check" : ""}
            >
              <span>
                <Button
                  onClick={breachSearchDialog.handleOpen}
                  startIcon={<CippIcons.MagnifyingGlassIcon />}
                  disabled={multiTenant}
                >
                  Run Breach Check
                </Button>
              </span>
            </Tooltip>
          </>
        }
      />
      <BreachSearchDialog createDialog={breachSearchDialog} />
    </>
  );
};

Page.getLayout = (page) => <DashboardLayout tenantGroupSupport={true}>{page}</DashboardLayout>;

export default Page;
