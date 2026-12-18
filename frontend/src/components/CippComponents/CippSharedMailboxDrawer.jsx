import { useEffect, useState } from "react";
import { CippIcons } from "../../utils/icon-registry"
import { Button, Stack } from "@mui/material";
import { useForm, useFormState } from "react-hook-form";
import { CippOffCanvas } from "./CippOffCanvas";
import CippFormComponent from "./CippFormComponent";
import { CippFormDomainSelector } from "./CippFormDomainSelector";
import { CippApiResults } from "./CippApiResults";
import { useSettings } from "../../hooks/use-settings";
import { ApiPostCall } from "../../api/ApiCall";
import { Grid } from "@mui/system";

export const CippSharedMailboxDrawer = ({
  buttonText = "Add Shared Mailbox",
  requiredPermissions = [],
  PermissionButton = Button,
}) => {
  const [drawerVisible, setDrawerVisible] = useState(false);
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

  const { isValid } = useFormState({ control: formControl.control });

  const createSharedMailbox = ApiPostCall({
    urlFromData: true,
    relatedQueryKeys: [`ListMailboxes-${tenantDomain}-true`, `ListMailboxes-${tenantDomain}-false`],
  });

  const handleSubmit = () => {
    const formData = formControl.getValues();
    const postData = {
      tenantID: tenantDomain,
      displayName: formData.displayName,
      username: formData.username,
      domain: formData.domain?.value,
      alias: formData.alias,
    };
    createSharedMailbox.mutate({
      url: "/api/AddSharedMailbox",
      data: postData,
      relatedQueryKeys: [`ListMailboxes-${tenantDomain}-true`, `ListMailboxes-${tenantDomain}-false`],
    });
  };

  const handleCloseDrawer = () => {
    setDrawerVisible(false);
    formControl.reset({
      displayName: "",
      username: "",
      domain: null,
      alias: "",
    });
  };

  // Reset form on successful creation, preserving the selected domain
  useEffect(() => {
    if (createSharedMailbox.isSuccess) {
      const domain = formControl.getValues("domain");
      formControl.reset({
        displayName: "",
        username: "",
        domain: domain,
        alias: "",
      });
    }
  }, [createSharedMailbox.isSuccess, formControl]);

  return (
    <>
      <PermissionButton
        {...(PermissionButton !== Button ? { requiredPermissions } : {})}
        onClick={() => setDrawerVisible(true)}
        startIcon={<CippIcons.Add />}
      >
        {buttonText}
      </PermissionButton>
      <CippOffCanvas
        title="Add Shared Mailbox"
        visible={drawerVisible}
        onClose={handleCloseDrawer}
        size="md"
        footer={
          <Stack spacing={2}>
            <CippApiResults apiObject={createSharedMailbox} />
            <div style={{ display: "flex", gap: "8px", justifyContent: "flex-start" }}>
              <Button
                variant="contained"
                color="primary"
                onClick={handleSubmit}
                disabled={createSharedMailbox.isPending || !isValid}
              >
                {createSharedMailbox.isPending
                  ? "Creating Mailbox..."
                  : createSharedMailbox.isSuccess
                  ? "Create Another Mailbox"
                  : "Create Shared Mailbox"}
              </Button>
              <Button variant="outlined" onClick={handleCloseDrawer}>
                Close
              </Button>
            </div>
          </Stack>
        }
      >
        <Grid container spacing={2}>
          <Grid size={{ md: 12, xs: 12 }}>
            <CippFormComponent
              type="textField"
              label="Display Name"
              name="displayName"
              formControl={formControl}
              validators={{ required: "Display Name is required" }}
              required
            />
          </Grid>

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
            <CippFormDomainSelector
              formControl={formControl}
              name="domain"
              label="Domain"
              required
            />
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
      </CippOffCanvas>
    </>
  );
};
