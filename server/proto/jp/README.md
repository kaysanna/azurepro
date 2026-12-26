# JP protocol schema

Standalone schema for the JP 1.0.0.16 client and asset revision
`3075915.3075915.3075915.3075915.3075915`. The CB2 schema in `../pb` is unchanged.

`JP.proto` reconstructs 1,852 messages, 265 enums and 6,045 fields from the
client's decoded metadata, ProtoMember attributes and native IL2CPP type table.
`constants.zig` contains the JP command IDs and 1,501 recovered error codes. Error codes use `u32` because the JP enum extends beyond 65535. `provenance.json` pins the exact
artifact hashes and records validation and limitations.

To reproduce from the exact matching decoded metadata and GameAssembly DLL:

```powershell
python generate.py path/to/decoded-global-metadata.dat path/to/GameAssembly.dll
```

Python's standard library is sufficient. The generator checks both input hashes;
it never executes the client. Encrypted metadata must be decoded first.

Metadata nesting is flattened where required. The generator reuses 734 legacy enum labels when normalized spelling and numeric value both match. Other enum values receive an enum-name prefix. `--legacy-schema-dir` selects the comparison schema (default `../pb`); `legacy-enum-map.json` records these matches. Error labels strip the metadata `ErrCode` prefix and reuse the old spelling only when both semantics and values match; see `error-code-map.json`. Fields named with Zig keywords receive `pb_`; these changes do not
change wire numbers or scalar encodings. Proto2 optional/repeated/required,
packed, ZigZag and fixed-size scalar settings are retained from ProtoMember
attributes. No original CB2 schema or handler is overwritten by these files.

The existing project proto generator parsed this schema; generated Zig passed
AST checks and semantic resolution of every declaration. This establishes static
schema consistency, not successful login or gameplay protocol compatibility.

The JP server's packet bindings live in `assets/jp/protocol/msg_gen_code.zon`.
Regenerate them with `python proto/jp/generate-bindings.py` from the repository
root, or add `--check` to verify the generated file. The generator cross-checks
command IDs in both JP schema files and resolves request and response types in
`JP.proto`. The binding covers the JP server's active transactions and typed
notifications. Unsupported commands have no registered handler.
