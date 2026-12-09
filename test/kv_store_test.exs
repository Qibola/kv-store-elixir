defmodule KvStoreTest do
  # Not async: the doctests use the shared application-wide store.
  use ExUnit.Case
  doctest KvStore
end
