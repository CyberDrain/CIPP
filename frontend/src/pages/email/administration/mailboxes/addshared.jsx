import { Divider } from "@mui/material";
import { Grid } from "@mui/system";
import { useForm } from "react-hook-form";
import { Layout as DashboardLayout } from "../../../../layouts/index";
import CippFormPage from "../../../../components/CippFormPages/CippFormPage";
import CippFormComponent from "../../../../components/CippComponents/CippFormComponent";
import { useSettings } from "../../../../hooks/use-settings";
import { CippFormDomainSelector } from "../../../../components/CippComponents/CippFormDomainSelector";

const AddSharedMailbox = () => {
  const tenantDomain = useSettings().currentTenant;

  const formControl = useForm({
    mode: "onChange",
    defaultValues: {
      displayName: "",
      username: "",
      domain: null,
      alias: "",
    },
  });

  return (
    <CippFormPage
      formControl={formControl}
      queryKey="AddSharedMailbox"
      title="Shared Mailbox"
      backButtonTitle="Mailbox Overview"
      postUrl="/api/AddSharedMailbox"
      resetForm={true}
      customDataformatter={(values) => {
        return {
          tenantID: tenantDomain,
          displayName: values.displayName,
          username: values.username,
          domain: values.domain?.value,
          alias: values.alias,
        };
      }}
    >
      <Grid container spacing={2}>
        <Grid size={{ md: 10, xs: 12 }}>
          <CippFormComponent
            type="textField"
            label="Display Name"
            name="displayName"
            formControl={formControl}
            validators={{ required: "Display Name is required" }}
            required
          />
        </Grid>

        <Divider sx={{ my: 2, width: "100%" }} />

        {/* Email */}
        <Grid size={{ md: 6, xs: 12 }}>
          <CippFormComponent
            type="textField"
            label="Username"
            name="username"
            formControl={formControl}
            validators={{ required: "Username is required" }}
            required
          />
        </Grid>
        <Grid size={{ md: 6, xs: 12 }}>
          <CippFormDomainSelector formControl={formControl} name="domain" label="Domain" required />
        </Grid>
        <Grid size={{ xs: 12 }}>
          <CippFormComponent
            type="textField"
            label="Alias (optional)"
            name="alias"
            formControl={formControl}
            helperText="A short unique name for the mailbox, not an email address (no @ or spaces). Only needed when the username is already in use on another domain."
          />
        </Grid>
      </Grid>
    </CippFormPage>
  );
};

AddSharedMailbox.getLayout = (page) => <DashboardLayout>{page}</DashboardLayout>;

export default AddSharedMailbox;
