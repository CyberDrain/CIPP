import { Box, Card, CardHeader, CardContent, Typography, Skeleton } from "@mui/material";
import { CippIcons } from "../../utils/icon-registry";
import { CippSankey } from "./CippSankey";
import { useRouter } from "next/router";

export const AuthMethodCard = ({ data, isLoading, secureScore }) => {
  const router = useRouter();

  const processData = () => {
    if (!data || !Array.isArray(data) || data.length === 0) {
      return null;
    }

    const enabledUsers = data.filter((user) => user.AccountEnabled === true);
    if (enabledUsers.length === 0) {
      return null;
    }

    const phishableMethods = [
      "mobilePhone",
      "alternateMobilePhone",
      "officePhone",
      "email",
      "microsoftAuthenticatorPush",
      "softwareOneTimePasscode",
      "hardwareOneTimePasscode",
    ];
    const passkeyMethods = [
      "fido2SecurityKey",
      "passKeyDeviceBound",
      "passKeyDeviceBoundAuthenticator",
      "passKeyDeviceBoundWindowsHello",
      "x509Certificate",
    ];
    const phishResistantMethods = [...passkeyMethods, "windowsHelloForBusiness"];

    let singleFactor = 0;
    let notReported = 0;
    let phishableCount = 0;
    let phishResistantCount = 0;
    let phoneCount = 0;
    let authenticatorCount = 0;
    let passkeyCount = 0;
    let whfbCount = 0;

    enabledUsers.forEach((user) => {
      const methods = Array.isArray(user.MFAMethods) ? user.MFAMethods : user.MFAMethods ? [user.MFAMethods] : [];
      const hasRegistered = user.MFARegistration === true;

      // Per-user MFA forces registration at sign-in, it is not a method. Without Entra ID P1 the
      // registration report is not available, so these users' methods are unknown.
      if (user.MFARegistration == null && methods.length === 0) {
        notReported++;
        return;
      }

      if (!hasRegistered || methods.length === 0) {
        singleFactor++;
        return;
      }

      const hasPhishResistant = methods.some((m) => phishResistantMethods.includes(m));
      const hasPhishable = methods.some((m) => phishableMethods.includes(m));

      if (hasPhishResistant) {
        phishResistantCount++;
        if (methods.some((m) => passkeyMethods.includes(m))) {
          passkeyCount++;
        }
        if (methods.includes("windowsHelloForBusiness")) {
          whfbCount++;
        }
      } else if (hasPhishable) {
        phishableCount++;
        if (
          methods.includes("mobilePhone") ||
          methods.includes("alternateMobilePhone") ||
          methods.includes("officePhone") ||
          methods.includes("email")
        ) {
          phoneCount++;
        }
        if (
          methods.includes("microsoftAuthenticatorPush") ||
          methods.includes("softwareOneTimePasscode") ||
          methods.includes("hardwareOneTimePasscode")
        ) {
          authenticatorCount++;
        }
      } else {
        phishableCount++;
        authenticatorCount++;
      }
    });

    if (notReported === enabledUsers.length) {
      if (!secureScore?.usersTotal) return { message: "Needs Microsoft Entra ID P1" };
      const admins = secureScore.adminsTotal
        ? ` and ${secureScore.adminsRegistered ?? 0} of ${secureScore.adminsTotal} admins`
        : "";
      return {
        message: `${secureScore.usersRegistered ?? 0} of ${secureScore.usersTotal} users${admins} registered (Secure Score). Method details need Entra ID P1.`,
      };
    }

    const mfaPercentage = (
      ((phishableCount + phishResistantCount) / enabledUsers.length) *
      100
    ).toFixed(1);
    const phishResistantPercentage = ((phishResistantCount / enabledUsers.length) * 100).toFixed(1);

    const links = [
      { source: "Users", target: "Single factor", value: singleFactor },
      { source: "Users", target: "Phishable", value: phishableCount },
      { source: "Users", target: "Phish resistant", value: phishResistantCount },
    ];
    if (notReported > 0) links.push({ source: "Users", target: "Not reported", value: notReported });

    if (phoneCount > 0) links.push({ source: "Phishable", target: "Phone", value: phoneCount });
    if (authenticatorCount > 0)
      links.push({ source: "Phishable", target: "Authenticator", value: authenticatorCount });

    if (passkeyCount > 0)
      links.push({ source: "Phish resistant", target: "Passkey", value: passkeyCount });
    if (whfbCount > 0) links.push({ source: "Phish resistant", target: "WHfB", value: whfbCount });

    const description = `${mfaPercentage}% of enabled users have MFA configured. ${phishResistantPercentage}% use phish-resistant authentication methods.`;

    return {
      nodes: [
        { id: "Users", nodeColor: "hsl(28, 100%, 53%)" },
        { id: "Single factor", nodeColor: "hsl(0, 100%, 50%)" },
        { id: "Not reported", nodeColor: "hsl(0, 0%, 60%)" },
        { id: "Phishable", nodeColor: "hsl(39, 100%, 50%)" },
        { id: "Phone", nodeColor: "hsl(39, 100%, 45%)" },
        { id: "Authenticator", nodeColor: "hsl(39, 100%, 55%)" },
        { id: "Phish resistant", nodeColor: "hsl(99, 70%, 50%)" },
        { id: "Passkey", nodeColor: "hsl(140, 70%, 50%)" },
        { id: "WHfB", nodeColor: "hsl(160, 70%, 50%)" },
      ],
      links,
      description,
    };
  };

  const processedData = processData();

  const handleNodeClick = (node) => {
    let filters = [];

    switch (node.id) {
      case "Users":
        filters = [{ id: "AccountEnabled", value: "Yes" }];
        break;
      case "Single factor":
        filters = [
          { id: "AccountEnabled", value: "Yes" },
          { id: "MFARegistration", value: "No" },
        ];
        break;
      case "Phishable":
        filters = [
          { id: "AccountEnabled", value: "Yes" },
          { id: "MFARegistration", value: "Yes" },
        ];
        break;
      case "Phish resistant":
        filters = [
          { id: "AccountEnabled", value: "Yes" },
          { id: "MFARegistration", value: "Yes" },
        ];
        break;
      default:
        return;
    }

    router.push({
      pathname: "/identity/reports/mfa-report",
      query: { filters: JSON.stringify(filters) },
    });
  };

  const handleLinkClick = (link) => {
    let filters = [];

    if (link.source.id === "Users" && link.target.id === "Single factor") {
      filters = [
        { id: "AccountEnabled", value: "Yes" },
        { id: "MFARegistration", value: "No" },
      ];
    } else if (link.source.id === "Users" && link.target.id === "Phishable") {
      filters = [
        { id: "AccountEnabled", value: "Yes" },
        { id: "MFARegistration", value: "Yes" },
      ];
    } else if (link.source.id === "Users" && link.target.id === "Phish resistant") {
      filters = [
        { id: "AccountEnabled", value: "Yes" },
        { id: "MFARegistration", value: "Yes" },
      ];
    } else if (link.source.id === "Phishable") {
      filters = [
        { id: "AccountEnabled", value: "Yes" },
        { id: "MFARegistration", value: "Yes" },
      ];
    } else if (link.source.id === "Phish resistant") {
      filters = [
        { id: "AccountEnabled", value: "Yes" },
        { id: "MFARegistration", value: "Yes" },
      ];
    }

    if (filters.length > 0) {
      router.push({
        pathname: "/identity/reports/mfa-report",
        query: { filters: JSON.stringify(filters) },
      });
    }
  };

  return (
    <Card sx={{ flex: 1, height: "100%" }}>
      <CardHeader
        title={
          <Box
            onClick={() => router.push("/identity/reports/mfa-report")}
            sx={{
              display: "flex",
              alignItems: "center",
              gap: 1,
              cursor: "pointer",
              width: "fit-content",
              "&:hover": { textDecoration: "underline" },
            }}
          >
            <CippIcons.People sx={{ fontSize: 24 }} />
            <Typography variant="h6">All users auth methods</Typography>
          </Box>
        }
        sx={{ pb: 1 }}
      />
      <CardContent sx={{ pb: 0 }}>
        <Box sx={{ height: { xs: 360, md: 300 } }}>
          {isLoading ? (
            <Skeleton variant="rectangular" width="100%" height={300} />
          ) : processedData?.links ? (
            <CippSankey
              data={{ nodes: processedData.nodes, links: processedData.links }}
              onNodeClick={handleNodeClick}
              onLinkClick={handleLinkClick}
            />
          ) : (
            <Box
              sx={{
                display: "flex",
                alignItems: "center",
                justifyContent: "center",
                height: "100%",
                width: "100%",
              }}
            >
              <Typography variant="body2" sx={{
                color: "text.secondary"
              }}>
                {processedData?.message ?? "No authentication method data available"}
              </Typography>
            </Box>
          )}
        </Box>
      </CardContent>
      {!isLoading && processedData?.description && (
        <CardContent sx={{ pt: 2 }}>
          <Typography variant="body2" sx={{
            color: "text.secondary"
          }}>
            {processedData.description}
          </Typography>
        </CardContent>
      )}
    </Card>
  );
};
