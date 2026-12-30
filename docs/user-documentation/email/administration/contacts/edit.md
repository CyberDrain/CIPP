# Edit Contact

The **Edit Contact** action on [README.md](README.md "mention") opens this page for the selected contact.

{% hint style="warning" %}
Contacts synchronised from on-premises Active Directory cannot be edited here and have to be changed at the source.
{% endhint %}

| Field                           | Description                                                                                                                                                             |
| ------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Display Name                    | The display name for the contact. Required.                                                                                                                             |
| First Name                      | The first name for the contact.                                                                                                                                         |
| Last Name                       | The last name for the contact.                                                                                                                                          |
| Email                           | The email address for the contact. Required, and validated as an email address. Saving updates both the address shown on the contact and the address mail is routed to. |
| Hidden from Global Address List | A toggle to set whether this contact should be hidden from the Global Address List.                                                                                     |
| Company Name                    | The company name of the contact.                                                                                                                                        |
| Job Title                       | The contact's job title.                                                                                                                                                |
| Street Address                  | The street address for the contact.                                                                                                                                     |
| City                            | The city for the contact.                                                                                                                                               |
| State                           | The state or province for the contact.                                                                                                                                  |
| Postal Code                     | The postal code for the contact.                                                                                                                                        |
| Country                         | The country for the contact. Select a valid option from the drop down.                                                                                                  |
| Mobile Phone                    | The mobile phone for the contact.                                                                                                                                       |
| Business Phone                  | The business phone for the contact.                                                                                                                                     |
| Website                         | A web address to record against the contact.                                                                                                                            |
| Mail Tip                        | A short message Outlook shows to anyone composing mail to this contact.                                                                                                 |

Clearing a box removes the value from the contact. Display Name and Email are required, and a country can be changed but not removed. Exchange also refuses to remove the last remaining part of an address, and the save then shows an error.

{% include "../../../../../.gitbook/includes/feature-request.md" %}
