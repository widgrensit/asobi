-module(asobi_jsonb).
-moduledoc """
Size-bound checks for values headed into an unbounded `jsonb` column.

A `jsonb` column has no server-side size limit of its own, so any field a
client can populate through a changeset cast is a lever for an oversized
payload unless something checks it first (asobi#169, asobi#216). This is
the one place that idiom lives, shared by every schema and controller that
needs it rather than a per-call-site copy.
""".

-export([within_limit/2, check/2, default_metadata_bytes/0]).

-doc "Whether `Value` encodes to JSON of at most `MaxBytes` bytes. Unencodable is `false`.".
-spec within_limit(dynamic(), non_neg_integer()) -> boolean().
within_limit(Value, MaxBytes) ->
    check(Value, MaxBytes) =:= ok.

-doc """
Checks that `Value` encodes to JSON of at most `MaxBytes` bytes.

Unlike `within_limit/2` it tells "too big" (`too_large`) apart from "not valid
JSON at all" (`not_encodable`), for a caller that reports the reason to a
client or a log: shrinking a payload doesn't fix the latter.
""".
-spec check(dynamic(), non_neg_integer()) -> ok | too_large | not_encodable.
check(Value, MaxBytes) ->
    try iolist_size(json:encode(Value)) of
        Size when Size =< MaxBytes -> ok;
        _ -> too_large
    catch
        _:_ -> not_encodable
    end.

-doc """
The shared size ceiling, in bytes, for a metadata annotation field: 16384.

Bulk-data fields such as cloud-save and storage values set their own, larger
limit.
""".
-spec default_metadata_bytes() -> non_neg_integer().
default_metadata_bytes() -> 16384.
