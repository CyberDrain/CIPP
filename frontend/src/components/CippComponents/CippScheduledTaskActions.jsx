
import { CippIcons } from "../../utils/icon-registry"
import { usePermissions } from "../../hooks/use-permissions";

// The scheduler form drops an alert's tenant list and alert settings, so an alert opens on its own page.
// A visible alert task is not in the alert list, so it stays here.
const openAlertOr = (openTask, query = "") => (row) => {
  if (/^Get-CIPPAlert/i.test(row.Command) && /^true$/i.test(row.Hidden)) {
    window.location.href = `/tenant/administration/alert-configuration/alert?id=${row.RowKey}${query}`;
  } else {
    openTask(row);
  }
};

export const CippScheduledTaskActions = (drawerHandlers = {}, { hideActions = [] } = {}) => {
  const { checkPermissions } = usePermissions();
  const canWriteScheduler = checkPermissions(["CIPP.Scheduler.ReadWrite"]);
  const canReadScheduler = checkPermissions(["CIPP.Scheduler.Read", "CIPP.Scheduler.ReadWrite"]);

  return [
    {
      label: "View Task Details",
      link: "/cipp/scheduler/task?id=[RowKey]",
      pinned: true,
      icon: <CippIcons.EyeIcon />,
      condition: () => canReadScheduler,
    },
    {
      label: "Run Now",
      type: "POST",
      url: "/api/AddScheduledItem",
      data: { RowKey: "RowKey", RunNow: true },
      icon: <CippIcons.PlayArrow />,
      confirmText: "Are you sure you want to run [Name]?",
      allowResubmit: true,
      condition: () => canWriteScheduler,
    },
    {
      label: "Edit Job",
      pinned: true,
      customFunction: openAlertOr(
        drawerHandlers.openEditDrawer ||
          ((row) => {
            window.location.href = `/cipp/scheduler/job?id=${row.RowKey}`;
          })
      ),
      multiPost: false,
      icon: <CippIcons.Edit />,
      color: "success",
      showInActionsMenu: true,
      noConfirm: true,
      condition: () => canWriteScheduler,
    },
    {
      label: "Clone Job",
      customFunction: openAlertOr(
        drawerHandlers.openCloneDrawer ||
          ((row) => {
            window.location.href = `/cipp/scheduler/job?id=${row.RowKey}&Clone=True`;
          }),
        "&clone=true"
      ),
      multiPost: false,
      icon: <CippIcons.CopyAll />,
      color: "success",
      showInActionsMenu: true,
      noConfirm: true,
      condition: () => canWriteScheduler,
    },
    {
      label: "Delete Job",
      icon: <CippIcons.Delete />,
      type: "POST",
      url: "/api/RemoveScheduledItem",
      data: { id: "RowKey" },
      confirmText: "Are you sure you want to delete this job?",
      multiPost: false,
      condition: () => canWriteScheduler,
    },
  ].filter((action) => !hideActions.includes(action.label));
};
