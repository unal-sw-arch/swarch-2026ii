import { useEffect } from "react";
import { STUDIO_URL } from "../config";

export default function StudioRedirect() {
  useEffect(() => {
    window.location.replace(`${STUDIO_URL}/upload`);
  }, []);
  return (
    <main className="mx-auto max-w-3xl px-4 pt-28">
      <p>
        Opening NexoPlay Studio…{" "}
        <a href={`${STUDIO_URL}/upload`} className="underline">
          Continue to Studio
        </a>
      </p>
    </main>
  );
}
