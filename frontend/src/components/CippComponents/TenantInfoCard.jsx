import { Box, Card, CardHeader, CardContent, Link as MuiLink, Typography, Skeleton } from "@mui/material";
import Link from "next/link";
import { useEffect, useState } from "react";
import { CippIcons } from "../../utils/icon-registry";
import { CippCopyToClipBoard } from "./CippCopyToClipboard";
import { CippTimeAgo } from "./CippTimeAgo";

// Entra Connect syncs every 30 minutes, so a day without one means the sync is broken.
const SYNC_STALE_HOURS = 24;

export const TenantInfoCard = ({ data, isLoading, tenantFilter }) => {
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    const timer = setInterval(() => setNow(Date.now()), 60000);
    return () => clearInterval(timer);
  }, []);
  const isStale = (value) =>
    (now - new Date(value ?? NaN).getTime()) / 3600000 > SYNC_STALE_HOURS;

  return (
    <Card sx={{ height: "100%" }}>
      <CardHeader
        title={
          <MuiLink
            component={Link}
            href={`/tenant/manage/edit?tenantFilter=${encodeURIComponent(tenantFilter ?? "")}`}
            color="inherit"
            underline="hover"
            sx={{ display: "inline-flex", alignItems: "center", gap: 1 }}
          >
            <CippIcons.Business sx={{ fontSize: 20 }} />
            <Typography variant="subtitle1">Tenant</Typography>
          </MuiLink>
        }
        sx={{ pb: 1.5 }}
      />
      <CardContent>
        <Box sx={{ display: "flex", flexDirection: "column", gap: 2 }}>
          <Box>
            <Typography variant="caption" sx={{
              color: "text.secondary"
            }}>
              Name
            </Typography>
            {isLoading ? (
              <Skeleton width={150} height={24} />
            ) : (
              <Typography variant="body1" sx={{
                fontWeight: 500
              }}>
                {data?.displayName || "Not Available"}
              </Typography>
            )}
          </Box>
          <Box>
            <Typography variant="caption" sx={{
              color: "text.secondary"
            }}>
              Tenant ID
            </Typography>
            <Box sx={{ mt: 0.5 }}>
              {isLoading ? (
                <Skeleton width={200} height={24} />
              ) : data?.id ? (
                <CippCopyToClipBoard text={data.id} type="chip" />
              ) : (
                <Typography variant="body2" sx={{
                  fontSize: "0.75rem"
                }}>
                  Not Available
                </Typography>
              )}
            </Box>
          </Box>
          <Box sx={{ display: "flex", flexWrap: "wrap", columnGap: 4, rowGap: 2 }}>
            <Box>
              <Typography variant="caption" sx={{
                color: "text.secondary"
              }}>
                Primary Domain
              </Typography>
              <Box sx={{ mt: 0.5 }}>
                {isLoading ? (
                  <Skeleton width={180} height={24} />
                ) : data?.verifiedDomains?.find((d) => d.isDefault)?.name ? (
                  <CippCopyToClipBoard
                    text={data.verifiedDomains.find((d) => d.isDefault).name}
                    type="chip"
                  />
                ) : (
                  <Typography variant="body2" sx={{
                    fontSize: "0.75rem"
                  }}>
                    Not Available
                  </Typography>
                )}
              </Box>
            </Box>
            <Box>
              <Typography variant="caption" sx={{
                color: "text.secondary"
              }}>
                Identities
              </Typography>
              {isLoading ? (
                <Skeleton width={220} height={24} />
              ) : !data ? (
                <Typography variant="body2" sx={{
                  fontSize: "0.75rem"
                }}>
                  Not Available
                </Typography>
              ) : data.onPremisesSyncEnabled === true ? (
                <>
                  <Typography variant="body1" sx={{
                    fontWeight: 500
                  }}>
                    Hybrid
                  </Typography>
                  <Typography variant="caption" sx={{
                    display: "block",
                    color: isStale(data.onPremisesLastSyncDateTime) ? "warning.main" : "text.secondary"
                  }}>
                    Last sync:{" "}
                    {data.onPremisesLastSyncDateTime ? (
                      <CippTimeAgo data={data.onPremisesLastSyncDateTime} />
                    ) : (
                      "Never"
                    )}
                  </Typography>
                  {data.onPremisesLastPasswordSyncDateTime && (
                    <Typography variant="caption" sx={{
                      display: "block",
                      color: isStale(data.onPremisesLastPasswordSyncDateTime)
                        ? "warning.main"
                        : "text.secondary"
                    }}>
                      Last password sync: <CippTimeAgo data={data.onPremisesLastPasswordSyncDateTime} />
                    </Typography>
                  )}
                </>
              ) : (
                <Typography variant="body1" sx={{
                  fontWeight: 500
                }}>
                  Cloud only
                </Typography>
              )}
            </Box>
          </Box>
        </Box>
      </CardContent>
    </Card>
  );
};
