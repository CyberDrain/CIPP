import { useEffect, useState } from "react";
import licenseBackfillManager from "../utils/cipp-license-backfill-manager";

/**
 * Hook to trigger re-render when license backfill completes
 * Use this in components that display licenses to automatically update
 * when missing licenses are fetched from the API
 * 
 * @returns {Object} Object containing updateTrigger
 */
export const useLicenseBackfill = () => {
  const [updateTrigger, setUpdateTrigger] = useState(0);

  useEffect(() => {
    // Subscribe to backfill completion events
    const unsubscribe = licenseBackfillManager.addCallback(() => {
      // Trigger re-render by updating state
      setUpdateTrigger((prev) => prev + 1);
    });

    return () => {
      unsubscribe();
    };
  }, []);

  return {
    updateTrigger, // Can be used as a key to force re-render if needed
  };
};
