import React from "react";
import ReactDOM from "react-dom/client";
import App from "./App.tsx";
import AdminPage from "./pages/AdminPage.tsx";
import './index.css'
import { BrowserRouter, Routes, Route } from "react-router-dom";
import { RecoilRoot } from "recoil";

ReactDOM.createRoot(document.getElementById("root")!).render(


  <RecoilRoot>
    <BrowserRouter>
      <Routes>
        <Route path="/admin" element={<AdminPage />} />
        <Route path="/*" element={<App />} />
      </Routes>
    </BrowserRouter>
  </RecoilRoot>

);
