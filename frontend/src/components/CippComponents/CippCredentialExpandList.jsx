import { Fragment, useCallback, useState } from "react";
import { CippIcons } from "../../utils/icon-registry";
import {
  Box,
  Button,
  IconButton,
  List,
  ListItem,
  ListItemText,
  Menu,
  MenuItem,
  Typography,
} from "@mui/material";
import { CippApiDialog } from "./CippApiDialog";
import { useIsMutating } from "@tanstack/react-query";
import { useDialog } from "../../hooks/use-dialog";
import { ADD_CLIENT_SECRET_DEFAULTS, ADD_CLIENT_SECRET_FIELDS } from "./AppRegistrationActions.jsx";

const credentialPrimaryLabel = (cred, credentialType) => {
  if (credentialType === "password") {
    const name = cred.displayName || cred.hint || "Secret";
    return cred.endDateTime
      ? `${name} (expires ${new Date(cred.endDateTime).toLocaleString()})`
      : name;
  }
  const name =
    cred.displayName || cred.customKeyIdentifier || cred.subject || "Certificate";
  return cred.endDateTime
    ? `${name} (expires ${new Date(cred.endDateTime).toLocaleString()})`
    : name;
};

export const CippCredentialExpandList = ({
  credentials = [],
  credentialType,
  appType,
  graphObjectId,
  tenantFilter,
  canRemove,
  onRemoved,
  canAdd = false,
  onAdded,
}) => {
  const [menuAnchor, setMenuAnchor] = useState(null);
  const [menuCred, setMenuCred] = useState(null);
  const addDialog = useDialog();
  const rotateDialog = useDialog();
  const [rotateCred, setRotateCred] = useState(null);
  const removeDialog = useDialog();
  const [removeCred, setRemoveCred] = useState(null);
  const isRemoving =
    useIsMutating({
      predicate: ({ state: { variables } }) =>
        variables?.data?.Action === "Remove" && variables.data.Id === graphObjectId,
    }) > 0;

  const canAddSecret = canAdd && credentialType === "password";
  const canRotate = canRemove && credentialType === "password";

  const closeMenu = useCallback(() => {
    setMenuAnchor(null);
    setMenuCred(null);
  }, []);

  const removalMessage =
    credentialType === "password"
      ? "Remove this client secret? Applications using it will stop authenticating."
      : "Remove this certificate credential?";

  const openRemove = useCallback(() => {
    if (!menuCred) {
      return;
    }
    setRemoveCred(menuCred);
    closeMenu();
    removeDialog.handleOpen();
  }, [menuCred, closeMenu, removeDialog]);

  const openRotate = useCallback(() => {
    if (!menuCred) {
      return;
    }
    setRotateCred(menuCred);
    closeMenu();
    rotateDialog.handleOpen();
  }, [menuCred, closeMenu, rotateDialog]);

  const addSecretButton = canAddSecret ? (
    <Box sx={{ px: 1, pb: 1 }}>
      <Button size="small" startIcon={<CippIcons.Add />} onClick={() => addDialog.handleOpen()}>
        Add secret
      </Button>
    </Box>
  ) : null;

  const addSecretDialog = canAddSecret ? (
    <CippApiDialog
      createDialog={addDialog}
      title="Add client secret"
      allowResubmit={true}
      dialogAfterEffect={() => {
        if (typeof onAdded === "function") {
          onAdded();
        }
      }}
      row={{ id: graphObjectId, Tenant: tenantFilter }}
      fields={ADD_CLIENT_SECRET_FIELDS}
      defaultvalues={ADD_CLIENT_SECRET_DEFAULTS}
      api={{
        type: "POST",
        url: "/api/ExecManageAppCredentials",
        data: {
          Id: "id",
          AppType: `!${appType}`,
          Action: "!Add",
          CredentialType: "!password",
        },
      }}
    />
  ) : null;

  const rotateSecretDialog = canRotate ? (
    <CippApiDialog
      createDialog={rotateDialog}
      title="Rotate client secret"
      allowResubmit={true}
      dialogAfterEffect={() => {
        if (typeof onAdded === "function") {
          onAdded();
        } else if (typeof onRemoved === "function") {
          onRemoved();
        }
      }}
      row={{ id: graphObjectId, Tenant: tenantFilter, keyId: rotateCred?.keyId }}
      api={{
        type: "POST",
        url: "/api/ExecManageAppCredentials",
        data: {
          Id: "id",
          AppType: `!${appType}`,
          Action: "!Rotate",
          CredentialType: "!password",
          KeyId: "keyId",
        },
      }}
      confirmText="Rotate this client secret? A new secret with the same name is created and the current one is deleted immediately - anything still using the old secret will stop working until updated with the new value."
    />
  ) : null;

  const removeCredentialDialog = canRemove ? (
    <CippApiDialog
      // Removing a certificate rewrites the app's whole list, so a second removal must wait for the first.
      createDialog={{
        ...removeDialog,
        handleClose: () => !isRemoving && removeDialog.handleClose(),
      }}
      title={credentialType === "password" ? "Remove client secret" : "Remove certificate"}
      dialogAfterEffect={() => {
        if (typeof onRemoved === "function") {
          onRemoved();
        }
      }}
      row={{ id: graphObjectId, Tenant: tenantFilter, keyId: removeCred?.keyId }}
      api={{
        type: "POST",
        url: "/api/ExecManageAppCredentials",
        data: {
          tenantFilter: `!${tenantFilter}`,
          Id: "id",
          AppType: `!${appType}`,
          Action: "!Remove",
          CredentialType: `!${credentialType}`,
          KeyId: "keyId",
        },
      }}
      confirmText={removalMessage}
    />
  ) : null;

  // The key keeps an open dialog and its result when the list becomes empty or gets its first entry.
  const dialogs = (
    <Fragment key="dialogs">
      {addSecretDialog}
      {rotateSecretDialog}
      {removeCredentialDialog}
    </Fragment>
  );

  if (!credentials.length) {
    return (
      <Box sx={{ py: 2, px: 3 }}>
        {addSecretButton}
        <Typography variant="body2" sx={{
          color: "text.secondary"
        }}>
          No {credentialType === "password" ? "secrets" : "certificates"} configured.
        </Typography>
        {dialogs}
      </Box>
    );
  }

  return (
    <Box sx={{ px: 2, pb: 2 }}>
      {addSecretButton}
      <List dense disablePadding>
        {credentials.map((cred, idx) => {
          const keyId = cred.keyId;
          return (
            <ListItem
              key={keyId || idx}
              divider={idx < credentials.length - 1}
              secondaryAction={
                canRemove && keyId ? (
                  <IconButton
                    edge="end"
                    aria-label="credential actions"
                    onClick={(e) => {
                      setMenuAnchor(e.currentTarget);
                      setMenuCred(cred);
                    }}
                  >
                    <CippIcons.MoreVert fontSize="small" />
                  </IconButton>
                ) : null
              }
            >
              <ListItemText
                primary={credentialPrimaryLabel(cred, credentialType)}
                secondary={keyId ? `keyId: ${keyId}` : undefined}
                slotProps={{
                  primary: { variant: "body2" },
                  secondary: { variant: "caption" }
                }} />
            </ListItem>
          );
        })}
      </List>
      {canRemove && (
        <Menu anchorEl={menuAnchor} open={Boolean(menuAnchor)} onClose={closeMenu}>
          {canRotate && (
            <MenuItem onClick={openRotate}>Rotate</MenuItem>
          )}
          <MenuItem onClick={openRemove} sx={{ color: "error.main" }}>
            Remove
          </MenuItem>
        </Menu>
      )}
      {dialogs}
    </Box>
  );
};
