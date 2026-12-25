-module(asobi_group_roles).
-moduledoc """
Group roles and the permission checks built on them.

The hierarchy is `owner` > `admin` > `moderator` > `member`. A role can act on
lower roles but never on an equal or higher one.
""".

-export([rank/1, can_manage/2, can_kick/2, can_promote/3, can_update_group/1]).
-export([valid_role/1]).

-doc "The numeric rank of a role. An unknown role ranks as `member`.".
-spec rank(binary()) -> non_neg_integer().
rank(~"owner") -> 100;
rank(~"admin") -> 75;
rank(~"moderator") -> 50;
rank(~"member") -> 0;
rank(_) -> 0.

-doc "Whether `Role` is one of the four roles.".
-spec valid_role(binary()) -> boolean().
valid_role(~"owner") -> true;
valid_role(~"admin") -> true;
valid_role(~"moderator") -> true;
valid_role(~"member") -> true;
valid_role(_) -> false.

-doc "Whether `ActorRole` outranks `TargetRole`.".
-spec can_manage(binary(), binary()) -> boolean().
can_manage(ActorRole, TargetRole) ->
    rank(ActorRole) > rank(TargetRole).

-doc """
Whether `ActorRole` may remove a member with `TargetRole`: a moderator or above,
outranking the target.
""".
-spec can_kick(binary(), binary()) -> boolean().
can_kick(ActorRole, TargetRole) ->
    rank(ActorRole) >= rank(~"moderator") andalso
        rank(ActorRole) > rank(TargetRole).

-doc """
Whether `ActorRole` may give a member `NewRole`: an admin or above, outranking
the new role, which is never `owner`.
""".
-spec can_promote(binary(), binary(), binary()) -> boolean().
can_promote(ActorRole, _TargetCurrentRole, NewRole) ->
    rank(ActorRole) >= rank(~"admin") andalso
        rank(ActorRole) > rank(NewRole) andalso
        NewRole =/= ~"owner".

-doc "Whether `Role` may edit the group's settings: an admin or above.".
-spec can_update_group(binary()) -> boolean().
can_update_group(Role) ->
    rank(Role) >= rank(~"admin").
