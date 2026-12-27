#include <cassert>
#include <cstdlib>
#include <iostream>

#include "Bridge/SessionJournal.hpp"

int main()
{
    char dir[] = "/tmp/levelup-journal-XXXXXX";
    assert(mkdtemp(dir));
    levelup::SessionJournal first(dir, 1), restarted(dir, 1), other(dir, 2);
    assert(!first.exists() && first.reserve("A"));
    assert(restarted.exists() && restarted.game() == "A");
    assert(!restarted.reserve("B") && !restarted.reserve("A"));
    assert(!other.exists() && !other.clear("A"));
    assert(!first.clear("B") && first.exists());
    assert(restarted.clear("A") && first.reserve("B"));
    assert(first.clear("B") && !first.exists());
    assert(rmdir(dir) == 0);
    std::cout << "PASS: single-session reservation, restart, account isolation and release\n";
}
