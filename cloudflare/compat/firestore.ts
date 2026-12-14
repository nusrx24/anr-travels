import {getApps, initializeApp} from
  "@ljoukov/firebase-admin-cloudflare/app";
import {
  Bytes,
  CollectionReference,
  DocumentReference,
  DocumentSnapshot,
  FieldPath,
  Firestore,
  GeoPoint,
  getFieldValueKind,
  Query,
  QueryDocumentSnapshot,
  QuerySnapshot,
  Timestamp,
  Transaction,
  WriteBatch,
} from "@ljoukov/firebase-admin-cloudflare/firestore";

const serviceAccountJson = process.env.GOOGLE_SERVICE_ACCOUNT_JSON;

if (serviceAccountJson && getApps().length === 0) {
  initializeApp({serviceAccountJson});
}

// ---------------------------------------------------------------------------
// Compatibility patches for @ljoukov/firebase-admin-cloudflare (0.0.2)
//
// The upstream library omits or diverges from firebase-admin/firestore on:
// 1. Transaction.get(query)      — only supported DocumentReference, not Query
// 2. Transaction.getAll(...refs) — missing (breaks bookings, cancels, SMS)
// 3. CollectionReference.doc()   — throws when called with no ID (auto-ID)
// 4. Nested FieldValue sentinels — throws on nested serverTimestamp() etc.
// 5. Query.where(FieldPath.documentId(), op, string) — sent stringValue
//    instead of referenceValue (breaks sms_counters monthly queries)
// 6. Transaction rollback on thrown errors — avoids dangling read locks
// ---------------------------------------------------------------------------

const AUTO_ID_CHARS =
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";

function generateAutoId(length = 20): string {
  const bytes = new Uint8Array(length);
  globalThis.crypto.getRandomValues(bytes);
  let out = "";
  for (const byte of bytes) {
    out += AUTO_ID_CHARS[byte % AUTO_ID_CHARS.length];
  }
  return out;
}

function parseIsoTimestamp(value?: string | null): Timestamp | null {
  if (!value) return null;
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? null : Timestamp.fromDate(date);
}

function decodeDocPath(
  resourceName: string,
  databaseResourceName: string,
): string {
  const prefix = `${databaseResourceName}/documents/`;
  if (!resourceName.startsWith(prefix)) {
    throw new Error(`Unexpected document name '${resourceName}'`);
  }
  return resourceName.slice(prefix.length);
}

type RestFirestoreValue = Record<string, unknown>;

function decodeRestValue(
  value: RestFirestoreValue,
  firestore: Firestore,
  databaseResourceName: string,
): unknown {
  if ("nullValue" in value) return null;
  if ("booleanValue" in value) return value.booleanValue;
  if ("integerValue" in value) {
    const n = Number(value.integerValue);
    return Number.isFinite(n) && Number.isSafeInteger(n) ?
      n : value.integerValue;
  }
  if ("doubleValue" in value) return value.doubleValue;
  if ("stringValue" in value) return value.stringValue;
  if ("bytesValue" in value) {
    return Bytes.fromBase64String(String(value.bytesValue));
  }
  if ("timestampValue" in value) {
    const date = new Date(String(value.timestampValue));
    return Number.isNaN(date.getTime()) ?
      value.timestampValue : Timestamp.fromDate(date);
  }
  if ("referenceValue" in value) {
    const docPath = decodeDocPath(
      String(value.referenceValue), databaseResourceName);
    return firestore.doc(docPath);
  }
  if ("geoPointValue" in value) {
    const geo = value.geoPointValue as {latitude: number; longitude: number};
    return new GeoPoint(geo.latitude, geo.longitude);
  }
  if ("arrayValue" in value) {
    const arr = (value.arrayValue as {values?: RestFirestoreValue[]})
      ?.values ?? [];
    return arr.map((entry) =>
      decodeRestValue(entry, firestore, databaseResourceName));
  }
  if ("mapValue" in value) {
    const fields =
      (value.mapValue as {fields?: Record<string, RestFirestoreValue>})
        ?.fields ?? {};
    const out: Record<string, unknown> = {};
    for (const [key, entry] of Object.entries(fields)) {
      out[key] = decodeRestValue(entry, firestore, databaseResourceName);
    }
    return out;
  }
  return null;
}

type RestDocument = {
  name: string;
  fields?: Record<string, RestFirestoreValue>;
  createTime?: string;
  updateTime?: string;
};

function decodeRestDocument(
  doc: RestDocument,
  firestore: Firestore,
  databaseResourceName: string,
): Record<string, unknown> {
  const fields = doc.fields ?? {};
  const out: Record<string, unknown> = {};
  for (const [key, val] of Object.entries(fields)) {
    out[key] = decodeRestValue(val, firestore, databaseResourceName);
  }
  return out;
}

function isPlainObject(value: unknown): value is Record<string, unknown> {
  if (typeof value !== "object" || value === null) return false;
  const proto = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}

const SAFE_SEGMENT = /^[A-Za-z_][A-Za-z0-9_]*$/;

function escapeSegment(segment: string): string {
  return SAFE_SEGMENT.test(segment) ?
    segment :
    `\`${segment.replace(/\\/g, "\\\\").replace(/`/g, "\\`")}\``;
}

function encodeSimpleRestValue(
  value: unknown,
  firestore: Firestore,
): RestFirestoreValue {
  if (value === null) return {nullValue: null};
  if (typeof value === "boolean") return {booleanValue: value};
  if (typeof value === "number") {
    return Number.isInteger(value) && Number.isSafeInteger(value) ?
      {integerValue: String(value)} : {doubleValue: value};
  }
  if (typeof value === "string") return {stringValue: value};
  if (value instanceof Timestamp) {
    return {timestampValue: value.toDate().toISOString()};
  }
  if (value instanceof Date) return {timestampValue: value.toISOString()};
  if (value instanceof Bytes) return {bytesValue: value.toBase64()};
  if (value instanceof GeoPoint) {
    return {geoPointValue: {latitude: value.latitude,
      longitude: value.longitude}};
  }
  if (value instanceof DocumentReference) {
    const rest = (firestore as unknown as {
      _getRestClient(): {documentResourceName(path: string): string};
    })._getRestClient();
    return {referenceValue: rest.documentResourceName(value.path)};
  }
  if (Array.isArray(value)) {
    return {
      arrayValue: {
        values: value.map((entry) => encodeSimpleRestValue(entry, firestore)),
      },
    };
  }
  if (isPlainObject(value)) {
    const fields: Record<string, RestFirestoreValue> = {};
    for (const [k, v] of Object.entries(value)) {
      if (v !== undefined) fields[k] = encodeSimpleRestValue(v, firestore);
    }
    return {mapValue: {fields}};
  }
  throw new Error("Unsupported value type in nested FieldValue transform.");
}

function encodeNestedFieldTransform(
  kind: string,
  fieldPath: string,
  fieldValue: {elements?: unknown[]; operand?: unknown},
  firestore: Firestore,
): Record<string, unknown> {
  if (kind === "serverTimestamp") {
    return {fieldPath, setToServerValue: "REQUEST_TIME"};
  }
  if (kind === "arrayUnion") {
    const elements = Array.isArray(fieldValue.elements) ?
      fieldValue.elements : [];
    return {
      fieldPath,
      appendMissingElements: {
        values: elements.map((e) => encodeSimpleRestValue(e, firestore)),
      },
    };
  }
  if (kind === "arrayRemove") {
    const elements = Array.isArray(fieldValue.elements) ?
      fieldValue.elements : [];
    return {
      fieldPath,
      removeAllFromArray: {
        values: elements.map((e) => encodeSimpleRestValue(e, firestore)),
      },
    };
  }
  if (kind === "increment") {
    return {fieldPath,
      increment: encodeSimpleRestValue(fieldValue.operand, firestore)};
  }
  if (kind === "maximum") {
    return {fieldPath,
      maximum: encodeSimpleRestValue(fieldValue.operand, firestore)};
  }
  if (kind === "minimum") {
    return {fieldPath,
      minimum: encodeSimpleRestValue(fieldValue.operand, firestore)};
  }
  throw new Error(`Unsupported nested FieldValue transform '${kind}'.`);
}

function extractNestedFieldValues(
  data: Record<string, unknown>,
  firestore: Firestore,
): {
  cleaned: Record<string, unknown>;
  extraTransforms: Record<string, unknown>[];
  extraDeletes: string[];
} {
  const extraTransforms: Record<string, unknown>[] = [];
  const extraDeletes: string[] = [];

  function walkNested(
    obj: Record<string, unknown>,
    parentPath: string,
  ): Record<string, unknown> {
    const out: Record<string, unknown> = {};
    for (const [key, val] of Object.entries(obj)) {
      const childPath = `${parentPath}.${escapeSegment(key)}`;
      const kind = getFieldValueKind(val);
      if (kind === "delete") {
        extraDeletes.push(childPath);
        continue;
      }
      if (kind) {
        extraTransforms.push(encodeNestedFieldTransform(
          kind, childPath,
          val as {elements?: unknown[]; operand?: unknown}, firestore));
        continue;
      }
      if (isPlainObject(val)) {
        out[key] = walkNested(val, childPath);
      } else {
        out[key] = val;
      }
    }
    return out;
  }

  const cleaned: Record<string, unknown> = {};
  for (const [key, val] of Object.entries(data)) {
    // Top-level FieldValues are handled natively by @ljoukov/firebase-admin-cloudflare.
    if (getFieldValueKind(val)) {
      cleaned[key] = val;
    } else if (isPlainObject(val)) {
      const basePath = key.includes(".") ? key : escapeSegment(key);
      cleaned[key] = walkNested(val, basePath);
    } else {
      cleaned[key] = val;
    }
  }
  return {cleaned, extraTransforms, extraDeletes};
}

type WriteRecord = {
  update?: {name: string; fields: Record<string, unknown>};
  updateMask?: {fieldPaths: string[]};
  updateTransforms?: Record<string, unknown>[];
  currentDocument?: {exists: boolean};
};

function mergeExtraTransforms(
  write: WriteRecord,
  extraTransforms: Record<string, unknown>[],
  extraDeletes: string[],
): void {
  if (extraTransforms.length > 0) {
    write.updateTransforms = [
      ...(write.updateTransforms ?? []),
      ...extraTransforms,
    ];
  }
  if (extraDeletes.length > 0 && write.updateMask) {
    write.updateMask.fieldPaths = [
      ...write.updateMask.fieldPaths,
      ...extraDeletes,
    ];
  }
}

type InternalRestClient = {
  databaseResourceName(): string;
  documentResourceName(path: string): string;
  runQuery(options: {
    parentResourceName: string;
    structuredQuery: unknown;
    transaction?: string;
  }): Promise<Array<{document?: RestDocument; readTime?: string}>>;
  batchGetDocuments(options: {
    documentNames: string[];
    transaction?: string;
  }): Promise<Array<{found?: RestDocument; missing?: string;
    readTime?: string}>>;
  commit(options: {writes: WriteRecord[]; transaction?: string}):
    Promise<{commitTime?: string; writeResults?: Array<{updateTime?: string}>}>;
  authedFetch(input: string, init: RequestInit): Promise<Response>;
  baseUrl: string;
};

type InternalFirestore = Firestore & {
  _getRestClient(): InternalRestClient;
  rest: InternalRestClient;
};

type InternalQuery = Query & {
  firestore: InternalFirestore;
  collectionPath: string;
  allDescendants: boolean;
  _buildStructuredQueryRequest(): {
    rest: InternalRestClient;
    parentResourceName: string;
    structuredQuery: unknown;
    shouldReverse: boolean;
  };
};

type InternalTransaction = Transaction & {
  firestore: InternalFirestore;
  transactionId: string;
  writes: WriteRecord[];
  didWrite: boolean;
};

const PATCHED = Symbol.for("anr.cloudflare.firestore.patched");

if (!(Transaction.prototype as unknown as Record<symbol, boolean>)[PATCHED]) {
  (Transaction.prototype as unknown as Record<symbol, boolean>)[PATCHED] = true;

  // 1. CollectionReference.doc() without ID -> generate auto-ID
  const origColDoc = CollectionReference.prototype.doc;
  CollectionReference.prototype.doc = function (
    this: CollectionReference,
    documentId?: string,
  ): DocumentReference {
    return origColDoc.call(
      this, documentId === undefined ? generateAutoId() : documentId);
  };

  // 2. Query.where(FieldPath.documentId(), op, string | string[])
  const origQueryWhere = Query.prototype.where;
  Query.prototype.where = function (
    this: InternalQuery,
    fieldPathOrFilter: unknown,
    op?: unknown,
    value?: unknown,
  ): Query {
    const normalized = fieldPathOrFilter instanceof FieldPath ?
      fieldPathOrFilter.toString() : fieldPathOrFilter;
    if (normalized === "__name__" && op !== undefined) {
      const toDocRef = (entry: unknown): unknown => {
        if (typeof entry !== "string") return entry;
        const trimmed = entry.trim().replace(/^\/+/, "");
        if (!trimmed) return entry;
        const path = trimmed.includes("/") ?
          trimmed : `${this.collectionPath}/${trimmed}`;
        return this.firestore.doc(path);
      };
      const converted = Array.isArray(value) ?
        value.map(toDocRef) : toDocRef(value);
      return origQueryWhere.call(
        this, fieldPathOrFilter as never, op as never, converted);
    }
    return origQueryWhere.call(
      this, fieldPathOrFilter as never, op as never, value);
  };

  // 3. Transaction.get(refOrQuery) — support both DocumentReference and Query
  const origTxGet = Transaction.prototype.get;
  Transaction.prototype.get = async function (
    this: InternalTransaction,
    refOrQuery: DocumentReference | Query,
  ): Promise<DocumentSnapshot | QuerySnapshot> {
    if (refOrQuery instanceof Query) {
      if (this.didWrite) {
        throw new Error(
          "Firestore transactions require all reads to be performed before " +
          "writes.");
      }
      const q = refOrQuery as InternalQuery;
      const {rest, parentResourceName, structuredQuery, shouldReverse} =
        q._buildStructuredQueryRequest();
      const responses = await rest.runQuery({
        parentResourceName,
        structuredQuery,
        transaction: this.transactionId,
      });
      const dbName = rest.databaseResourceName();
      const docs: QueryDocumentSnapshot[] = [];
      for (const entry of responses) {
        if (!entry.document) continue;
        const docPath = decodeDocPath(entry.document.name, dbName);
        const ref = this.firestore.doc(docPath);
        docs.push(new QueryDocumentSnapshot({
          ref,
          data: decodeRestDocument(entry.document, this.firestore, dbName),
          createTime: parseIsoTimestamp(entry.document.createTime),
          updateTime: parseIsoTimestamp(entry.document.updateTime),
          readTime: parseIsoTimestamp(entry.readTime),
        } as never));
      }
      if (shouldReverse) docs.reverse();
      return new QuerySnapshot(docs);
    }
    return origTxGet.call(this, refOrQuery);
  } as unknown as Transaction["get"];

  // 4. Transaction.getAll(...refs)
  (Transaction.prototype as unknown as {
    getAll(...refs: DocumentReference[]): Promise<DocumentSnapshot[]>;
  }).getAll = async function (
    this: InternalTransaction,
    ...refs: DocumentReference[]
  ): Promise<DocumentSnapshot[]> {
    if (this.didWrite) {
      throw new Error(
        "Firestore transactions require all reads to be performed before " +
        "writes.");
    }
    if (refs.length === 0) return [];
    const rest = this.firestore._getRestClient();
    const dbName = rest.databaseResourceName();
    const docNames = refs.map((ref) => rest.documentResourceName(ref.path));
    const responses = await rest.batchGetDocuments({
      documentNames: docNames,
      transaction: this.transactionId,
    });
    const byName = new Map<
      string,
      {found?: RestDocument; missing?: string; readTime?: string}
    >();
    for (const resp of responses) {
      const name = resp.found?.name ?? resp.missing;
      if (name) byName.set(name, resp);
    }
    return refs.map((ref, i) => {
      const resp = byName.get(docNames[i]);
      if (!resp || !resp.found) {
        return new DocumentSnapshot({
          ref,
          exists: false,
          data: null,
          readTime: parseIsoTimestamp(resp?.readTime),
        } as never);
      }
      return new DocumentSnapshot({
        ref,
        exists: true,
        data: decodeRestDocument(resp.found, this.firestore, dbName),
        createTime: parseIsoTimestamp(resp.found.createTime),
        updateTime: parseIsoTimestamp(resp.found.updateTime),
        readTime: parseIsoTimestamp(resp.readTime),
      } as never);
    });
  };

  // 5. Nested FieldValue transforms on Transaction & WriteBatch
  const wrapQueuedWrites = (
    proto: {
      create: (...args: unknown[]) => unknown;
      set: (...args: unknown[]) => unknown;
      update: (...args: unknown[]) => unknown;
    },
  ) => {
    const origCreate = proto.create;
    proto.create = function (
      this: {firestore: InternalFirestore; writes: WriteRecord[]},
      ref: DocumentReference,
      data: Record<string, unknown>,
    ) {
      const {cleaned, extraTransforms, extraDeletes} =
        extractNestedFieldValues(data, this.firestore);
      const res = origCreate.call(this, ref, cleaned);
      mergeExtraTransforms(
        this.writes[this.writes.length - 1], extraTransforms, extraDeletes);
      return res;
    };

    const origSet = proto.set;
    proto.set = function (
      this: {firestore: InternalFirestore; writes: WriteRecord[]},
      ref: DocumentReference,
      data: Record<string, unknown>,
      options?: unknown,
    ) {
      const {cleaned, extraTransforms, extraDeletes} =
        extractNestedFieldValues(data, this.firestore);
      const res = origSet.call(this, ref, cleaned, options);
      mergeExtraTransforms(
        this.writes[this.writes.length - 1], extraTransforms, extraDeletes);
      return res;
    };

    const origUpdate = proto.update;
    proto.update = function (
      this: {firestore: InternalFirestore; writes: WriteRecord[]},
      ref: DocumentReference,
      dataOrField: unknown,
      ...restArgs: unknown[]
    ) {
      if (isPlainObject(dataOrField)) {
        const {cleaned, extraTransforms, extraDeletes} =
          extractNestedFieldValues(dataOrField, this.firestore);
        const res = origUpdate.call(this, ref, cleaned);
        mergeExtraTransforms(
          this.writes[this.writes.length - 1], extraTransforms, extraDeletes);
        return res;
      }
      return origUpdate.call(this, ref, dataOrField, ...restArgs);
    };
  };

  wrapQueuedWrites(Transaction.prototype as never);
  wrapQueuedWrites(WriteBatch.prototype as never);

  // Also support nested FieldValue on DocumentReference.create/set/update
  const origDocCreate = DocumentReference.prototype.create;
  DocumentReference.prototype.create = async function (
    this: DocumentReference & {firestore: InternalFirestore},
    data: Record<string, unknown>,
  ) {
    const {extraTransforms, extraDeletes} =
      extractNestedFieldValues(data, this.firestore);
    if (extraTransforms.length === 0 && extraDeletes.length === 0) {
      return origDocCreate.call(this, data);
    }
    const batch = this.firestore.batch();
    batch.create(this, data);
    const results = await batch.commit();
    return results[0];
  };

  const origDocSet = DocumentReference.prototype.set;
  DocumentReference.prototype.set = async function (
    this: DocumentReference & {firestore: InternalFirestore},
    data: Record<string, unknown>,
    options?: unknown,
  ) {
    const {extraTransforms, extraDeletes} =
      extractNestedFieldValues(data, this.firestore);
    if (extraTransforms.length === 0 && extraDeletes.length === 0) {
      return origDocSet.call(this, data, options as never);
    }
    const batch = this.firestore.batch();
    batch.set(this, data, options as never);
    const results = await batch.commit();
    return results[0];
  };

  const origDocUpdate = DocumentReference.prototype.update;
  DocumentReference.prototype.update = async function (
    this: DocumentReference & {firestore: InternalFirestore},
    dataOrField: unknown,
    ...restArgs: unknown[]
  ) {
    if (isPlainObject(dataOrField)) {
      const {extraTransforms, extraDeletes} =
        extractNestedFieldValues(dataOrField, this.firestore);
      if (extraTransforms.length > 0 || extraDeletes.length > 0) {
        const batch = this.firestore.batch();
        batch.update(this, dataOrField);
        const results = await batch.commit();
        return results[0];
      }
    }
    return origDocUpdate.call(this, dataOrField as never, ...restArgs as []);
  };

  // 6. Transactions: retried after a RANDOM wait, rolled back when updateFn
  // throws.
  // - Two transactions that collide (two clerks booking the same seat, a
  //   double-tapped refund, two staff saves at once) are both aborted. The
  //   library retries after exactly 1 s, 2 s, 4 s…, so both collide again on
  //   every retry until both fail ("Transaction lock timeout"). Like
  //   Google's own SDK, wait a random part of that time, so one goes first.
  // - Rollback is awaited: Cloudflare may cancel a request still in flight
  //   when the response ends, and an abandoned transaction keeps its read
  //   locks (on the trip, the seats) until Firestore times it out, which
  //   would stall the next booking on the same trip.
  const origRunTx = Firestore.prototype.runTransaction;
  const RETRYABLE = new Set(["ABORTED", "UNAVAILABLE", "DEADLINE_EXCEEDED"]);
  Firestore.prototype.runTransaction = async function <T>(
    this: InternalFirestore,
    updateFn: (tx: Transaction) => Promise<T>,
    options?: {maxAttempts?: number},
  ): Promise<T> {
    const maxAttempts = options?.maxAttempts ?? 5;
    for (let attempt = 1; ; attempt++) {
      let openTxId: string | null = null;
      try {
        return await origRunTx.call(this, async (tx: Transaction) => {
          openTxId = (tx as InternalTransaction).transactionId;
          const result = await updateFn(tx);
          openTxId = null; // commit ends the transaction either way
          return result;
        }, {maxAttempts: 1});
      } catch (error) {
        if (openTxId) {
          const rest = this._getRestClient();
          const url =
            `${rest.baseUrl}/v1/${rest.databaseResourceName()}` +
            "/documents:rollback";
          await rest.authedFetch(url, {
            method: "POST",
            headers: {"content-type": "application/json"},
            body: JSON.stringify({transaction: openTxId}),
          }).catch(() => {});
        }
        const status = (error as {apiStatus?: unknown}).apiStatus;
        if (typeof status !== "string" || !RETRYABLE.has(status) ||
            attempt >= maxAttempts) {
          throw error;
        }
        const ceiling = Math.min(1000 * 2 ** (attempt - 1), 10_000);
        await new Promise((resolve) => setTimeout(resolve,
          ceiling * (0.2 + 0.8 * Math.random())));
      }
    }
  };
}

export * from "@ljoukov/firebase-admin-cloudflare/firestore";
