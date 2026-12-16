/**
 * Single place that works out what a student owes.
 * Same rule as the Fees page and the receipt:
 *   total = division fee + lunch (if taken) + bus (if taken) + inventory given
 */

// Map of division name -> fee. If a name is repeated, the first one created wins,
// in line with the Fees page.
function buildStandardFeeMap(standards) {
  const map = new Map();
  [...(standards || [])]
    .sort((a, b) => (a.id || 0) - (b.id || 0))
    .forEach((s) => {
      if (!map.has(s.std)) map.set(s.std, s.totalFees || 0);
    });
  return map;
}

// `student` must be loaded with `fees` and `studentInventory`.
function calculateStudentFees(student, standardFeeMap) {
  const tuitionFee = standardFeeMap.get(student.standard) || 0;
  const lunchFee = student.lunchAccepted ? student.lunchPrice || 0 : 0;
  const busFee = student.busAccepted ? student.busPrice || 0 : 0;
  const inventoryFee = (student.studentInventory || []).reduce((sum, i) => sum + (i.totalPrice || 0), 0);
  const totalFee = tuitionFee + lunchFee + busFee + inventoryFee;
  const paidFee = (student.fees || []).reduce((sum, f) => sum + (f.amount || 0), 0);
  return {
    tuitionFee,
    lunchFee,
    busFee,
    inventoryFee,
    totalFee,
    paidFee,
    remainingFee: Math.max(0, totalFee - paidFee),
  };
}

module.exports = { buildStandardFeeMap, calculateStudentFees };
