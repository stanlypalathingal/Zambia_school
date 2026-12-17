/* eslint-disable @typescript-eslint/no-explicit-any */
import React, { useState } from "react";
import axios from "axios";
import "../../styles/paymentForm.css";

export interface PaymentHead {
  key: string;
  label: string;
  charge: number;
  paid: number;
  due: number;
}

interface Props {
  studentId: number;
  heads: PaymentHead[];
  installments: string[];
  usedTitles: string[];
  /** Charges were changed on the page but not saved yet. */
  unsaved: boolean;
  onSaved: () => void;
}

const money = (n: number) =>
  `K ${n.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;

const today = () => {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
};

/** One payment, divided over school fees, lunch, bus and each item. Saved together. */
const PaymentForm: React.FC<Props> = ({ studentId, heads, installments, usedTitles, unsaved, onSaved }) => {
  const free = installments.filter((i) => !usedTitles.includes(i));
  const [amounts, setAmounts] = useState<Record<string, string>>({});
  const [installment, setInstallment] = useState(free[0] || "");
  const [date, setDate] = useState(today());
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  const rows = heads.filter((h) => h.charge > 0);
  const value = (key: string) => parseFloat(amounts[key] || "") || 0;
  const tooMuch = (h: PaymentHead) => value(h.key) > h.due + 0.001;
  const total = rows.reduce((sum, h) => sum + value(h.key), 0);
  const totalDue = rows.reduce((sum, h) => sum + h.due, 0);
  const blocked = unsaved || busy || total <= 0 || rows.some((h) => tooMuch(h) || value(h.key) < 0);

  const save = async (e: React.FormEvent) => {
    e.preventDefault();
    if (blocked) return;
    setBusy(true);
    setError("");
    try {
      await axios.post(`http://${window.location.hostname}:5000/fees/payments`, {
        studentId,
        amountDate: date,
        lines: rows.filter((h) => value(h.key) > 0).map((h) => ({
          key: h.key,
          amount: value(h.key),
          ...(h.key === "school" ? { installment } : {}),
        })),
      });
      alert(`Payment of ${money(total)} saved.`);
      onSaved();
    } catch (err: any) {
      setError(err?.response?.data?.error || "The payment could not be saved. Please try again.");
      setBusy(false);
    }
  };

  if (rows.length === 0) return <p>No charges are set for this student yet.</p>;

  return (
    <form className="payment-form" onSubmit={save}>
      {unsaved && (
        <div className="payment-note" role="status">
          You changed the meals, bus or items above. Press "Save Fee Options & Inventory Items" first, then record the payment.
        </div>
      )}
      {totalDue <= 0 && <div className="payment-done">All fees are fully paid.</div>}

      <div className="payment-table-wrap">
        <table>
          <thead>
            <tr><th>Payment for</th><th className="num">Charge</th><th className="num">Paid</th><th className="num">Due</th><th>Paying now (K)</th></tr>
          </thead>
          <tbody>
            {rows.map((h) => {
              const noInstallment = h.key === "school" && free.length === 0;
              return (
                <tr key={h.key}>
                  <td>
                    {h.label}
                    {h.key === "school" && h.due > 0 && (
                      noInstallment ? (
                        <small>All installments are already used.</small>
                      ) : (
                        <select aria-label="Installment" value={installment} onChange={(e) => setInstallment(e.target.value)}>
                          {free.map((i) => <option key={i} value={i}>{i} Installment</option>)}
                        </select>
                      )
                    )}
                  </td>
                  <td className="num">{money(h.charge)}</td>
                  <td className="num">{money(h.paid)}</td>
                  <td className={h.due > 0 ? "num due" : "num"}>{money(h.due)}</td>
                  <td>
                    {h.due <= 0 ? (
                      <span className="paid-label">Paid</span>
                    ) : (
                      <div className="pay-now">
                        <input
                          type="number" step="0.01" min="0" max={h.due} placeholder="0.00"
                          aria-label={`Amount for ${h.label}`}
                          value={amounts[h.key] || ""}
                          disabled={unsaved || noInstallment}
                          onChange={(e) => setAmounts({ ...amounts, [h.key]: e.target.value })}
                        />
                        <button type="button" className="full" disabled={unsaved || noInstallment}
                          onClick={() => setAmounts({ ...amounts, [h.key]: h.due.toFixed(2) })}>
                          Full
                        </button>
                      </div>
                    )}
                    {tooMuch(h) && <small className="bad">More than the due amount</small>}
                  </td>
                </tr>
              );
            })}
          </tbody>
          <tfoot>
            <tr><td colSpan={3}>Total</td><td className="num due">{money(totalDue)}</td><td><strong>{money(total)}</strong></td></tr>
          </tfoot>
        </table>
      </div>

      {error && <div className="payment-note bad" role="alert">{error}</div>}

      {totalDue > 0 && (
        <div className="payment-actions">
          <label htmlFor="payment-date">Payment date</label>
          <input id="payment-date" type="date" required value={date} onChange={(e) => setDate(e.target.value)} />
          <button type="submit" disabled={blocked}>{busy ? "Saving..." : `Save Payment${total > 0 ? ` of ${money(total)}` : ""}`}</button>
        </div>
      )}
    </form>
  );
};

export default PaymentForm;
