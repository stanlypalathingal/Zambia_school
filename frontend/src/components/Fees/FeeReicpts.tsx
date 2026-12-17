/* eslint-disable @typescript-eslint/no-explicit-any */
import { useEffect, useState } from "react";
import { feetable, getInstitutionNameAndLogo } from "../../apis/api";
import { buildFeeReceiptPdf } from "./feeReceiptPdf";

const FeeReicpts = ({ id , name } : {id : number ,name : any}) => {

  const [sName, setSName] = useState<string>('ST.VINCENT PALLOTTI SCHOOL ZAMBIA');
  const [sAddress, setSAddress] = useState<string>('WESTWOOD, LUSAKA, ZAMBIA');
  const fetchFeeData = async () => {
    try {
      const { data: allFeesData } = await feetable(id, '');
      createReceipt(allFeesData[0]);
    } catch (error) {
      console.error(error);
      alert("The receipt could not be created. Please try again.");
    }
  };

  useEffect(() => {
    const fetchInstituteName = async () => {
      try {
        const data = await getInstitutionNameAndLogo();
        if (data?.Institution_name && data.Institution_name !== 'School') {
          setSName(data.Institution_name);
        } else {
          setSName('ST.VINCENT PALLOTTI SCHOOL ZAMBIA');
        }
        if (data?.SchoolAddress) {
          setSAddress(data.SchoolAddress);
        }
      } catch (err) {
        console.error("Error fetching institute name:", err);
      }
    };
    fetchInstituteName();
  }, []);

  const createReceipt = (data: any) => {
    const schoolName = sName && sName !== 'School' ? sName : "ST.VINCENT PALLOTTI SCHOOL ZAMBIA";
    buildFeeReceiptPdf(data, name, schoolName, sAddress || "WESTWOOD, LUSAKA, ZAMBIA")
      .save(`${name}_fee_receipt_${new Date().getFullYear()}.pdf`);
  };

  return (
    <div>
      <h2>Get Receipt</h2>
      <button onClick={fetchFeeData} style={{ marginTop: '8px' }}>Generate Receipt</button>
    </div>
  );
};


export default FeeReicpts

