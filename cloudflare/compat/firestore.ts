import {getApps, initializeApp} from
  "@ljoukov/firebase-admin-cloudflare/app";

const serviceAccountJson = process.env.GOOGLE_SERVICE_ACCOUNT_JSON;

if (serviceAccountJson && getApps().length === 0) {
  initializeApp({serviceAccountJson});
}

export * from "@ljoukov/firebase-admin-cloudflare/firestore";
