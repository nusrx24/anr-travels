// Shared helpers for end-to-end checks. Refuses to run unless every Firebase
// service points at the ISOLATED e2e emulator ports from firebase.e2e.json.
import {createRequire} from "node:module";
import {randomBytes} from "node:crypto";

const require = createRequire(new URL("../functions/package.json",
  import.meta.url));

export const PROJECT = "demo-anr-travels";
export const AUTH_HOST = "127.0.0.1:9199";
export const FUNCTIONS_URL = `http://127.0.0.1:5101/${PROJECT}/us-central1`;

if (process.env.GCLOUD_PROJECT !== PROJECT ||
    !/:8186$/.test(process.env.FIRESTORE_EMULATOR_HOST || "") ||
    !/:9199$/.test(process.env.FIREBASE_AUTH_EMULATOR_HOST || "")) {
  throw new Error("Run through `npm run http` / `npm run ui` in e2e/ so the " +
    "isolated e2e emulators (Firestore 8186, Auth 9199) are used.");
}

const {initializeApp} = require("firebase-admin/app");
const {getFirestore, Timestamp} = require("firebase-admin/firestore");
const {getAuth} = require("firebase-admin/auth");
initializeApp({projectId: PROJECT});
export const db = getFirestore();
export const auth = getAuth();
export {Timestamp};

const {bookingSearchFields} = require("./lib/booking_search.js");

/** Booking search fields exactly as the server writes them. */
export const searchFields = (id, name, phone, departureAt) =>
  bookingSearchFields(id, name, phone, departureAt, departureAt.toMillis());

/** A random throwaway password; never written to disk or logs. */
export const newPassword = () => randomBytes(12).toString("hex");

/** Create an Auth user (emulator) and optional staff profile keyed by UID. */
export async function createStaff(email, password, profile) {
  // No password: the person sets one with a setup link.
  const user = await auth.createUser(password ? {email, password} : {email});
  if (profile) await db.collection("staff").doc(user.uid).set(profile);
  return user.uid;
}

/** Sign in through the Auth emulator REST API; returns a real ID token. */
export async function signIn(email, password) {
  const res = await fetch(`http://${AUTH_HOST}/identitytoolkit.googleapis.com` +
    "/v1/accounts:signInWithPassword?key=demo-api-key", {
    method: "POST", headers: {"Content-Type": "application/json"},
    body: JSON.stringify({email, password, returnSecureToken: true}),
  });
  const body = await res.json();
  if (!body.idToken) throw new Error("Sign-in failed: " + JSON.stringify(body));
  return body.idToken;
}

/** What the "Set your password" page does with a setup code. */
export async function usePasswordSetupCode(oobCode, newPassword) {
  const res = await fetch(`http://${AUTH_HOST}/identitytoolkit.googleapis.com` +
    "/v1/accounts:resetPassword?key=demo-api-key", {
    method: "POST", headers: {"Content-Type": "application/json"},
    body: JSON.stringify({oobCode, newPassword}),
  });
  const body = await res.json();
  if (!res.ok) throw new Error("Password setup failed: " + JSON.stringify(body));
}

/** Call a callable over HTTP exactly as the Flutter client does. */
export async function callHttp(name, data, idToken) {
  const headers = {"Content-Type": "application/json"};
  if (idToken) headers.Authorization = "Bearer " + idToken;
  const res = await fetch(`${FUNCTIONS_URL}/${name}`, {
    method: "POST", headers, body: JSON.stringify({data}),
  });
  const body = await res.json().catch(() => ({}));
  if (body.error) {
    const err = new Error(body.error.message);
    err.status = body.error.status;
    throw err;
  }
  return body.result;
}

/** A bus, layout draft, route and trip draft departing in `hours`. */
export async function seedTripDraft(tag, hours = 30) {
  const busId = "E2E" + tag.toUpperCase().replace(/[^A-Z0-9]/g, "");
  const now = Timestamp.now();
  await db.collection("buses").doc(busId).set({
    registration: busId, name: "E2E Coach " + tag, isAc: true, seatCount: 8,
    createdBy: "e2e", createdAt: now,
  });
  await db.collection("bus_layout_drafts").doc(busId).set({
    status: "draft", columns: 6, revision: 1, seatCount: 8,
    cells: [1, 2, 0, 3, 4, 0, 5, 6, 0, 7, 55, 0],
    updatedBy: "e2e", updatedAt: now,
  });
  const routeId = "e2e_route_" + tag;
  await db.collection("routes").doc(routeId).set({
    name: "Eravur → Colombo (" + tag + ")", stops: ["Eravur", "Colombo"],
    active: true, createdBy: "e2e", createdAt: now,
  });
  const tripId = "e2e_trip_" + tag;
  const dep = Date.now() + hours * 3600000;
  await db.collection("trip_drafts").doc(tripId).set({
    routeId, busId, status: "draft", fareMinor: 160000,
    departureAt: Timestamp.fromMillis(dep),
    arrivalAt: Timestamp.fromMillis(dep + 7 * 3600000),
    createdBy: "e2e", createdAt: now,
  });
  return {busId, routeId, tripId};
}
