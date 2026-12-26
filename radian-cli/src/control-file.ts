import { dataRoot } from "./control.ts";
import { controlFilePath, EndpointError, type ControlRecord, readControlFile } from "./browse/endpoint.ts";

export { controlFilePath, dataRoot, EndpointError };

export function requireControl(root: string, named = false): ControlRecord {
  return readControlFile(controlFilePath(root), undefined, true, named ? root : undefined);
}
