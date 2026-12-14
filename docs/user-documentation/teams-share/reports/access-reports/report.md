# View Access Report

View Access Report shows the contents of one finished SharePoint Advanced Management access report as a table you can filter and export. Open it with **View Report** on the [Access Reports](README.md) list, which is available once the report's status is Completed. The page title is the report's name, and the page works on a single tenant only.

The report holds counts only. It does not list the names of individual files or folders.

{% hint style="info" %}
If the report cannot be read, the table shows an error in place of rows. This happens when the report has been deleted ("The report was not found"), or when SharePoint Advanced Management is no longer available in the tenant. Return to the list and check the report's status before opening it again.
{% endhint %}

## Action Buttons

### Back to Access Reports

Returns to the [Access Reports](README.md) list.

## Table Details

The columns come from the report file Microsoft builds, so they follow Microsoft's report format rather than a fixed CIPP layout. CIPP turns Microsoft's column headings into column names, so they read close to the headings in a report downloaded from the SharePoint admin center. Which columns appear depends on the report type.

**Site permissions reports**

One row per SharePoint site, or per OneDrive for a OneDrive report. Each row shows how many users can reach the site, permissions granted to guests, to Everyone, and to Everyone except external users, how many items have unique permissions, and sharing link counts.

**User permissions reports**

One row for each site a reported user can reach. Microsoft builds a separate file for each user in the report, and CIPP adds one column so you can tell the rows apart:

| Column      | Description                                                                                                                                   |
| ----------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| Report File | The file in Microsoft's report that the row came from. Each user in the report has their own file, so rows for the same user share a value. |

{% include "../../../../../.gitbook/includes/feature-request.md" %}
