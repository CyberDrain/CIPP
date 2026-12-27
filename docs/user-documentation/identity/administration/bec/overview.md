---
description: Where monitored accounts sign in from, the latest cases and flagged accounts, and which monitored tenants need attention.
hidden: true
noIndex: true
---

# Overview

The Overview tab is the first tab of the Business Email Compromise page. It covers the selected tenant, or every tenant when **All Tenants** is selected. Select a card's title or **View all** to open the tab it comes from.

## Where Accounts Sign In From

A map of the places monitored accounts are known to sign in from. These are the locations CIPP has [learned](monitoring.md#learning) for each account, kept for 90 days after the last sign-in from them. The header shows how many places, countries and sign-ins the map covers. Select a marker to see which accounts sign in from that place, from which addresses, and how many sign-ins each has. Places come from the address of each sign-in and are approximate.

The map is empty for a tenant that is not monitored. Add it on the [Automated Monitoring](monitoring.md) tab.

## Latest Cases

The five newest [cases](README.md), with the tenant, the status, how long ago the case ran and its level. Select a case to open it. Above the list are the number of cases, how many are at level **High** and how many are still running.

## Latest Flagged Accounts

The five accounts [flagged](flagged-accounts.md) most recently, with what was found and the level. An account with a case opens that case; any other opens the **Flagged Accounts** tab.

## Monitored Tenants

How many [monitored tenants](monitoring.md) have both logs coming in, how many need attention and how many are still learning. The tenants that need attention are listed with the state of each log. Paused tenants are left out.
