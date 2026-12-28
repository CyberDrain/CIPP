import { Layout as DashboardLayout } from "../../../layouts/index";
import { CippIcons } from "../../../utils/icon-registry"
import { ApiPostCall } from "../../../api/ApiCall";
import { useEffect, useState } from "react";
import { CippTablePage } from "../../../components/CippComponents/CippTablePage";

const Page = () => {
  const pageTitle = "Timers";
  const apiUrl = "/api/ExecCippFunction";
  const apiData = { FunctionName: "Get-CIPPTimerFunctions" };
  const [data, setData] = useState([]);
  const simpleColumns = [
    "Priority",
    "Command",
    "Parameters",
    "Cron",
    "Timezone",
    "JitterMinutes",
    "JitterDelay",
    "NextOccurrence",
    "LastOccurrence",
  ];

  const offCanvas = {
    extendedInfoFields: simpleColumns,
    actions: [],
  };

  const fetchData = ApiPostCall({
    relatedQueryKeys: ["CippTimers"],
    onResult: (result) => setData(result),
  });

  const handleRefresh = () => {
    fetchData.mutate({ url: apiUrl, data: apiData });
  };

  useEffect(() => {
    if (!fetchData.isSuccess) {
      handleRefresh();
    }
  }, [fetchData.isSuccess]);

  return (
    <CippTablePage
      title={pageTitle}
      data={data}
      simpleColumns={simpleColumns}
      tenantInTitle={false}
      refreshFunction={handleRefresh}
      isFetching={fetchData.isPending}
      offCanvas={offCanvas}
      actions={[
        {
          label: "Run Now",
          type: "POST",
          url: apiUrl,
          data: { FunctionName: "Command", Parameters: "Parameters" },
          confirmText: "Do you want to run this task now?",
          allowResubmit: true,
          icon: <CippIcons.PlayArrow />,
        },
      ]}
    />
  );
};

Page.getLayout = (page) => <DashboardLayout usesTenant={false}>{page}</DashboardLayout>;

export default Page;
