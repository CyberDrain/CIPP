import { Box, Card, CardHeader, CardContent, Typography, Skeleton } from "@mui/material";
import { CippIcons } from "../../utils/icon-registry";
import { CippSankey } from "./CippSankey";
import { useRouter } from "next/router";

export const MFACard = ({ data, isLoading, secureScore }) => {
  const router = useRouter();
  // Process data inside component
  const processData = () => {
    if (!data || !Array.isArray(data) || data.length === 0) {
      return null;
    }

    const enabledUsers = data.filter((user) => user.AccountEnabled === true);
    if (enabledUsers.length === 0) {
      return null;
    }

    const counts = {};
    const add = (source, target) => {
      const key = `${source}|${target}`;
      counts[key] = (counts[key] || 0) + 1;
    };

    enabledUsers.forEach((user) => {
      const coveredByCA = user.CoveredByCA?.startsWith("Enforced") || false;
      const coveredBySD = user.CoveredBySD === true;
      const perUserEnabled = user.PerUser === "enforced" || user.PerUser === "enabled";
      // CoveredByCA carries an error text when the policies could not be read, and CoveredBySD is
      // null when security defaults could not be read. Neither means MFA is not enforced.
      const enforcementUnknown =
        (!coveredByCA && !user.CoveredByCA?.startsWith("Not Enforced")) || user.CoveredBySD == null;

      // Per-user MFA enforces registration, it is not one. Without Entra ID P1 the registration
      // report is not available, so registration is unknown.
      const registration =
        user.MFARegistration === true
          ? "MFA registered"
          : user.MFARegistration == null
          ? "Not reported"
          : "Not registered";
      const enforcement = perUserEnabled
        ? "Per-user MFA"
        : coveredByCA
        ? "CA policy"
        : coveredBySD
        ? "Security defaults"
        : enforcementUnknown
        ? "Unknown"
        : "No enforcement";
      add("Enabled users", registration);
      add(registration, enforcement);
    });

    const links = Object.entries(counts).map(([key, value]) => {
      const [source, target] = key.split("|");
      return { source, target, value };
    });

    const percent = (value) => (((value || 0) / enabledUsers.length) * 100).toFixed(1);
    const notReported = counts["Enabled users|Not reported"] || 0;
    const description =
      notReported === enabledUsers.length
        ? secureScore?.usersTotal
          ? `${secureScore.usersRegistered ?? 0} of ${secureScore.usersTotal} users registered for MFA (Secure Score).`
          : "MFA registration needs Microsoft Entra ID P1."
        : `${percent(counts["Enabled users|MFA registered"])}% of enabled users have registered MFA methods. ${percent(
            (counts["MFA registered|CA policy"] || 0) +
              (counts["MFA registered|Security defaults"] || 0) +
              (counts["MFA registered|Per-user MFA"] || 0)
          )}% are protected by policies requiring MFA.`;

    return {
      nodes: [
        { id: "Enabled users", nodeColor: "hsl(28, 100%, 53%)" },
        { id: "MFA registered", nodeColor: "hsl(99, 70%, 50%)" },
        { id: "Not registered", nodeColor: "hsl(39, 100%, 50%)" },
        { id: "Not reported", nodeColor: "hsl(0, 0%, 60%)" },
        { id: "CA policy", nodeColor: "hsl(99, 70%, 50%)" },
        { id: "Security defaults", nodeColor: "hsl(140, 70%, 50%)" },
        { id: "Per-user MFA", nodeColor: "hsl(200, 70%, 50%)" },
        { id: "No enforcement", nodeColor: "hsl(0, 100%, 50%)" },
        { id: "Unknown", nodeColor: "hsl(0, 0%, 60%)" },
      ],
      links,
      description,
    };
  };

  const processedData = processData();

  const handleNodeClick = (node) => {
    // Build filter based on clicked node
    let filters = [];

    switch (node.id) {
      case "Enabled users":
        filters = [{ id: "AccountEnabled", value: "Yes" }];
        break;
      case "MFA registered":
        filters = [
          { id: "AccountEnabled", value: "Yes" },
          { id: "MFARegistration", value: "Yes" },
        ];
        break;
      case "Not registered":
        filters = [
          { id: "AccountEnabled", value: "Yes" },
          { id: "MFARegistration", value: "No" },
        ];
        break;
      default:
        // For other nodes, don't navigate
        return;
    }

    // Navigate to MFA report with filters
    router.push({
      pathname: "/identity/reports/mfa-report",
      query: { filters: JSON.stringify(filters) },
    });
  };

  const handleLinkClick = (link) => {
    // Build filters based on the link's source and target
    let filters = [];

    if (link.source.id === "Enabled users" && link.target.id === "MFA registered") {
      filters = [
        { id: "AccountEnabled", value: "Yes" },
        { id: "MFARegistration", value: "Yes" },
      ];
    } else if (link.source.id === "Enabled users" && link.target.id === "Not registered") {
      filters = [
        { id: "AccountEnabled", value: "Yes" },
        { id: "MFARegistration", value: "No" },
      ];
    } else if (link.source.id === "MFA registered" && link.target.id === "CA policy") {
      filters = [
        { id: "AccountEnabled", value: "Yes" },
        { id: "MFARegistration", value: "Yes" },
      ];
      // Note: We can't easily filter by CoveredByCA in the table since it needs complex logic
    } else if (link.source.id === "MFA registered" && link.target.id === "Security defaults") {
      filters = [
        { id: "AccountEnabled", value: "Yes" },
        { id: "MFARegistration", value: "Yes" },
        { id: "CoveredBySD", value: "Yes" },
      ];
    } else if (link.source.id === "MFA registered" && link.target.id === "Per-user MFA") {
      filters = [{ id: "AccountEnabled", value: "Yes" }];
      // Note: Per-user MFA can be "enabled" or "enforced"
    } else if (
      link.source.id === "MFA registered" &&
      (link.target.id === "No enforcement" || link.target.id === "Unknown")
    ) {
      filters = [
        { id: "AccountEnabled", value: "Yes" },
        { id: "MFARegistration", value: "Yes" },
      ];
    } else if (link.source.id === "Not registered" && link.target.id === "CA policy") {
      filters = [
        { id: "AccountEnabled", value: "Yes" },
        { id: "MFARegistration", value: "No" },
      ];
    } else if (link.source.id === "Not registered" && link.target.id === "Security defaults") {
      filters = [
        { id: "AccountEnabled", value: "Yes" },
        { id: "MFARegistration", value: "No" },
        { id: "CoveredBySD", value: "Yes" },
      ];
    } else if (link.source.id === "Not registered" && link.target.id === "Per-user MFA") {
      filters = [
        { id: "AccountEnabled", value: "Yes" },
        { id: "MFARegistration", value: "No" },
      ];
    } else if (
      link.source.id === "Not registered" &&
      (link.target.id === "No enforcement" || link.target.id === "Unknown")
    ) {
      filters = [
        { id: "AccountEnabled", value: "Yes" },
        { id: "MFARegistration", value: "No" },
      ];
    }

    // Navigate to MFA report with filters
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
            <CippIcons.Person sx={{ fontSize: 24 }} />
            <Typography variant="h6">User authentication</Typography>
          </Box>
        }
        sx={{ pb: 1 }}
      />
      <CardContent sx={{ pb: 0 }}>
        <Box sx={{ height: { xs: 360, md: 300 } }}>
          {isLoading ? (
            <Skeleton variant="rectangular" width="100%" height={300} />
          ) : processedData ? (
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
                No MFA data available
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
