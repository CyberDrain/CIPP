import { useInfiniteQuery, useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import axios, { isAxiosError } from "axios";
import { useDispatch } from "react-redux";
import { showToast } from "../store/toasts";
import { getCippError } from "../utils/get-cipp-error";
import { buildVersionedHeaders } from "../utils/cippVersion";
import { impersonationCacheParams } from "../utils/impersonation";
import { isMultiTenantScope } from "../utils/tenant-selection";

const escapeRegExp = (value) => value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
const wildcardToRegExp = (pattern) =>
  new RegExp(`^${pattern.split("*").map(escapeRegExp).join(".*")}$`);
const matchesWildcardPattern = (queryKey, pattern) => wildcardToRegExp(pattern).test(queryKey);

// A table reading the reporting database or an All Tenants Graph cache only changes when that cache is synced.
const isCachedRead = (url, data) =>
  /[?&]UseReportDB=true/i.test(url ?? "") ||
  String(data?.UseReportDB).toLowerCase() === "true" ||
  (url === "/api/ListGraphRequest" && isMultiTenantScope(data));

// Endpoints that also update the cached rows they change, so cached tables do reload after them.
const CACHE_WRITE_THROUGH_URLS = new Set([
  "/api/ExecSetMailboxRule",
  "/api/ExecRemoveMailboxRule",
  "/api/ExecHVEUser",
  "/api/ExecModifyMBPerms",
  "/api/ExecModifyCalPerms",
  "/api/EditRoomMailbox",
]);

// "*" reloads everything; keys containing * are wildcards; other keys match exactly.
export function invalidateRelatedQueries(queryClient, relatedQueryKeys, url) {
  if (!relatedQueryKeys) return;
  const keys = Array.isArray(relatedQueryKeys) ? relatedQueryKeys : [relatedQueryKeys];
  const includeCached = CACHE_WRITE_THROUGH_URLS.has(url);
  setTimeout(() => {
    queryClient.invalidateQueries({
      predicate: (query) => {
        if (query.meta?.cachedRead && !includeCached) return false;
        const first = query.queryKey?.[0];
        return keys.some((key) =>
          key.includes("*") ? !!first && matchesWildcardPattern(String(first), key) : first === key,
        );
      },
    });
  }, 1000);
}

// A 4xx fails the same way on every attempt, except a timeout (408) or throttle (429).
const isNoRetryStatus = (status) =>
  status === 302 || status === 500 || (status >= 400 && status < 500 && status !== 408 && status !== 429);

// A row the server answered with an error status is reported next to the others instead of
// abandoning the rest of a bulk request; anything without a response (cancel, network) still throws.
const bulkRowFailure = (error) => {
  if (!error?.response) throw error;
  return { Results: [{ resultText: getCippError(error), state: "error" }] };
};

// The server's Retry-After (seconds) as ms, capped so a large hint can't hang a request indefinitely.
const getRetryAfterMs = (error) => {
  if (!isAxiosError(error)) return null;
  const headers = error.response?.headers;
  const raw = headers?.get?.("retry-after") ?? headers?.["retry-after"];
  const seconds = Number(raw);
  return Number.isFinite(seconds) && seconds > 0 ? Math.min(seconds * 1000, 60000) : null;
};

// react-query's default exponential backoff, but honouring the server's Retry-After when present so a
// throttled retry lands after the limit clears instead of hammering inside the window.
const retryDelayWithRetryAfter = (failureCount, error) =>
  getRetryAfterMs(error) ?? Math.min(1000 * 2 ** failureCount, 30000);

// A request the user cancelled (navigated away / hit Cancel) aborts the axios signal and surfaces as
// a CanceledError. That is expected, not a failure: never retry it and never raise an error toast.
const isCanceledError = (error) =>
  error?.code === "ERR_CANCELED" || error?.name === "CanceledError";

export function ApiGetCall(props) {
  const {
    url,
    queryKey,
    relatedQueryKeys,
    waiting = true,
    retry = 3,
    data,
    bulkRequest = false,
    toast = false,
    onResult,
    staleTime = 300000,
    refetchOnWindowFocus = false,
    refetchOnMount = true,
    refetchOnReconnect = true,
    keepPreviousData = false,
    refetchInterval = false,
    responseType = "json",
    convertToDataUrl = false,
  } = props;
  const queryClient = useQueryClient();
  const dispatch = useDispatch();
  const MAX_RETRIES = retry;
  const retryFn = (failureCount, error) => {
    if (isCanceledError(error)) return false;
    let returnRetry = true;
    if (failureCount >= MAX_RETRIES) {
      returnRetry = false;
    }
    if (isAxiosError(error) && isNoRetryStatus(error.response?.status ?? 0)) {
      if (
        error.response?.status === 302 &&
        error.response?.headers.get("location").includes("/.auth/login/aad")
      ) {
        queryClient.invalidateQueries({ queryKey: ["authmecipp"] });
      }
      returnRetry = false;
    }
    if (returnRetry === false && toast) {
      dispatch(
        showToast({
          message: `${getCippError(error)}`,
          title: `${
            error.config?.params?.tenantFilter ? error.config?.params?.tenantFilter : ""
          } Error`,
        }),
      );
    }
    return returnRetry;
  };

  const queryInfo = useQuery({
    enabled: waiting,
    queryKey: [queryKey],
    queryFn: async ({ signal }) => {
      if (bulkRequest && Array.isArray(data)) {
        const results = [];
        for (let i = 0; i < data.length; i++) {
          const element = data[i];
          try {
            const response = await axios.get(url, {
              signal: signal,
              params: { ...element, ...impersonationCacheParams() },
              headers: await buildVersionedHeaders(),
              cippQueryKey: queryKey,
            });
            results.push(response.data);
            if (onResult) {
              onResult(response.data); // Emit each result as it arrives
            }
          } catch (error) {
            const failed = bulkRowFailure(error);
            results.push(failed);
            if (onResult) {
              onResult(failed, { failed: true });
            }
          }
        }
        invalidateRelatedQueries(queryClient, relatedQueryKeys, url);
        return results;
      } else {
        const response = await axios.get(url, {
          signal: url === "/api/tenantFilter" ? null : signal,
          params: { ...data, ...impersonationCacheParams() },
          headers: await buildVersionedHeaders(),
          responseType: responseType,
          cippQueryKey: queryKey,
        });

        let responseData = response.data;

        // Convert blob to data URL if requested
        if (convertToDataUrl && responseType === "blob" && response.data) {
          responseData = await new Promise((resolve) => {
            const reader = new FileReader();
            reader.onloadend = () => resolve(reader.result);
            reader.readAsDataURL(response.data);
          });
        }

        if (onResult) {
          onResult(responseData); // Emit each result as it arrives
        }
        invalidateRelatedQueries(queryClient, relatedQueryKeys, url);
        return responseData;
      }
    },
    staleTime: staleTime,
    refetchOnWindowFocus: refetchOnWindowFocus,
    refetchOnMount: refetchOnMount,
    refetchOnReconnect: refetchOnReconnect,
    keepPreviousData: keepPreviousData,
    refetchInterval: refetchInterval,
    retry: retryFn,
    retryDelay: retryDelayWithRetryAfter,
  });
  return queryInfo;
}

export function ApiPostCall({ relatedQueryKeys, onResult }) {
  const queryClient = useQueryClient();

  const mutation = useMutation({
    mutationFn: async (props) => {
      const { url, data, bulkRequest, followUps, responseType } = props;
      if (followUps?.length) {
        // A failed primary request throws as usual and nothing else is sent. Once it has
        // succeeded, a failed follow-up is reported next to it rather than raised, so the
        // primary's results are never hidden behind a follow-up error.
        const primary = await axios.post(url, data, { headers: await buildVersionedHeaders() });
        if (onResult) {
          onResult(primary.data);
        }
        const results = [primary.data];
        for (const followUp of followUps) {
          try {
            const response = await axios.post(followUp.url, followUp.data, {
              headers: await buildVersionedHeaders(),
            });
            results.push(response.data);
          } catch (error) {
            results.push({
              Results:
                error.response?.data?.Results ?? `Failed ${followUp.url}: ${error.message}`,
            });
          }
        }
        return results;
      }
      if (bulkRequest && Array.isArray(data)) {
        const results = [];
        for (let i = 0; i < data.length; i++) {
          let element = data[i];
          try {
            const response = await axios.post(url, element, {
              headers: await buildVersionedHeaders(),
            });
            results.push(response.data);
            if (onResult) {
              onResult(response.data); // Emit each result as it arrives
            }
          } catch (error) {
            const failed = bulkRowFailure(error);
            results.push(failed);
            if (onResult) {
              onResult(failed, { failed: true });
            }
          }
        }
        return results;
      } else {
        // A Blob body (raw file block) is sent as its own type, not the JSON default.
        const headers = await buildVersionedHeaders(
          data instanceof Blob ? { "Content-Type": data.type || "application/octet-stream" } : {},
        );
        const response = await axios.post(url, data, { headers, ...(responseType && { responseType }) });
        if (onResult) {
          onResult(response.data); // Emit each result as it arrives
        }
        return response;
      }
    },
    onSuccess: (_result, variables) => {
      invalidateRelatedQueries(queryClient, relatedQueryKeys, variables?.url);
    },
  });

  return mutation;
}

// Paginated query keys whose next first page skips the server's response cache. Cleared on use.
const bypassResponseCache = new Set();

// The table Refresh button: reload from page one and make the server fetch fresh data.
export function resetQueryBypassingCache(queryClient, queryKey) {
  bypassResponseCache.add(queryKey);
  return queryClient.resetQueries({ queryKey: [queryKey], exact: true });
}

export function ApiGetCallWithPagination({
  url,
  queryKey,
  retry = 3,
  data,
  toast = false,
  waiting = true,
}) {
  const dispatch = useDispatch();
  const queryClient = useQueryClient();
  const MAX_RETRIES = retry;

  const retryFn = (failureCount, error) => {
    if (isCanceledError(error)) return false;
    let returnRetry = true;
    if (failureCount >= MAX_RETRIES) {
      returnRetry = false;
    }
    if (isAxiosError(error) && isNoRetryStatus(error.response?.status ?? 0)) {
      if (
        error.response?.status === 302 &&
        error.response?.headers.get("location").includes("/.auth/login/aad")
      ) {
        queryClient.invalidateQueries({ queryKey: ["authmecipp"] });
      }
      returnRetry = false;
    }

    if (returnRetry === false && toast) {
      dispatch(
        showToast({
          message: getCippError(error),
          title: "Error",
          toastError: error,
        }),
      );
    }
    return returnRetry;
  };

  const queryInfo = useInfiniteQuery({
    queryKey: [queryKey],
    meta: { cachedRead: isCachedRead(url, data) },
    enabled: waiting,
    queryFn: async ({ pageParam = null, signal }) => {
      const bypassCache = pageParam === null && bypassResponseCache.delete(queryKey);
      const response = await axios.get(url, {
        signal: signal,
        params: {
          ...data,
          ...pageParam,
          ...(bypassCache ? { InvalidateCIPPCache: true } : {}),
          ...impersonationCacheParams(),
        },
        headers: await buildVersionedHeaders(),
        cippQueryKey: queryKey,
      });
      return response.data;
    },
    getNextPageParam: (lastPage) => {
      // AllTenants pages only when the page opted into manualPagination.
      if (
        data?.noPagination ||
        data?.manualPagination === false ||
        (isMultiTenantScope(data) && data?.manualPagination !== true)
      ) {
        return undefined;
      }
      return lastPage?.Metadata?.nextLink ? { nextLink: lastPage.Metadata.nextLink } : undefined;
    },
    staleTime: 300000,
    refetchOnWindowFocus: false,
    retry: retryFn,
    retryDelay: retryDelayWithRetryAfter,
  });

  return queryInfo;
}
