/** Shows a stored payment title in words: "1st" -> "School Fees - 1st", "Item: Uniform" -> "Uniform". */
export const installmentLabel = (title?: string) => {
  const t = (title || "").trim();
  if (/^\d+(st|nd|rd|th)$/i.test(t)) return `School Fees - ${t}`;
  return t.replace(/^Item:\s*/i, "") || "Payment";
};
