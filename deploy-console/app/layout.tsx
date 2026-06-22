import type { Metadata } from "next";

import "./styles.css";

export const metadata: Metadata = {
  title: "PI Skeleton Deploy Console",
  description: "Run the PI Skeleton Docker deployment script and stream logs."
};

export default function RootLayout({
  children
}: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
